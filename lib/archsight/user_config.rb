# frozen_string_literal: true

require "yaml"
require "open3"
require "shellwords"
require "timeout"

module Archsight
  # The settings of the person running Archsight (tokens, URLs of other systems), one file with a section per
  # integration:
  #
  #   ~/.config/archsight/archsight.yaml      (ARCHSIGHT_CONFIG names another file)
  #     confluence:
  #       token: ...
  #       drawio: true
  #     jira:
  #       issue_url: https://jira.example.com/browse/{issue}
  #     github:
  #       token_command: gh auth token --hostname github.com
  #
  # Every setting can also be given as an environment variable, `ARCHSIGHT_<SECTION>_<KEY>`
  # (`ARCHSIGHT_CONFLUENCE_TOKEN`), which wins over the file; there need not be a file at all. Unknown sections and
  # keys are ignored. Errors name the file, never its content (it holds tokens).
  module UserConfig
    DEFAULT_PATH = File.join("~", ".config", "archsight", "archsight.yaml")

    class Error < StandardError; end

    # Environment variable names the importers (and `import/config/requiredEnv`) know a token by -> section
    TOKEN_VARIABLES = {
      "GITHUB_TOKEN" => "github", "GITLAB_TOKEN" => "gitlab", "GITEA_TOKEN" => "gitea", "JIRA_TOKEN" => "jira"
    }.freeze
    TOKEN_COMMAND_TIMEOUT = 15

    @token_cache = {}
    @token_mutex = Mutex.new

    module_function

    # @return [String] the configuration file: ARCHSIGHT_CONFIG or the default
    def path(env: ENV)
      File.expand_path(env["ARCHSIGHT_CONFIG"].to_s.strip.then { |p| p.empty? ? DEFAULT_PATH : p })
    end

    # @param path [String, nil] file to read instead of #path
    # @return [Hash] the whole file, {} if it does not exist
    # @raise [Error] if the file is not a YAML mapping
    def read(path: nil, env: ENV)
      file = path ? File.expand_path(path) : path(env: env)
      return {} unless File.file?(file)

      data = YAML.safe_load_file(file)
      return {} if data.nil?
      raise Error, "#{file} must contain a YAML mapping with a section per integration" unless data.is_a?(Hash)

      data
    rescue Psych::Exception
      raise Error, "#{file} is not valid YAML"
    end

    # @return [Hash] one section of the file, {} if it is missing or not a mapping
    def section(name, path: nil, env: ENV)
      value = read(path: path, env: env)[name.to_s]
      value.is_a?(Hash) ? value : {}
    end

    # The value of one setting: the environment variable ARCHSIGHT_<SECTION>_<KEY> (then the aliases) if it is set and not
    # blank, else the value in the file, else nil.
    # @param aliases [Array<String>] further environment variable names with the same meaning
    def setting(section, key, aliases: [], env: ENV, path: nil)
      names = ["ARCHSIGHT_#{section}_#{key}".upcase, *aliases]
      from_env = names.map { |name| env[name].to_s.strip }.find { |value| !value.empty? }
      return from_env if from_env

      section(section, path: path, env: env)[key.to_s]
    end

    # The token of an integration: `ARCHSIGHT_<SECTION>_TOKEN` (or the alias, e.g. GITHUB_TOKEN), else `token` in the
    # file, else the output of `token_command` (file, or `ARCHSIGHT_<SECTION>_TOKEN_COMMAND`), e.g.
    # `gh auth token --hostname github.com`. The command is split like a shell line but run without a shell, once per
    # process. Neither token nor command output is ever put into an error.
    # @return [String, nil]
    # @raise [Error] if the command cannot be run or fails
    def token(section, aliases: [], env: ENV, path: nil)
      direct = setting(section, "token", aliases: aliases, env: env, path: path).to_s.strip
      return direct unless direct.empty?

      command = setting(section, "token_command", env: env, path: path).to_s.strip
      command.empty? ? nil : token_from_command(section, command)
    end

    # @return [String, nil] the token behind an environment variable name of TOKEN_VARIABLES, else the variable itself
    def token_for_variable(name, env: ENV)
      section = TOKEN_VARIABLES[name]
      return env[name].to_s.strip.then { |v| v.empty? ? nil : v } unless section

      token(section, aliases: [name], env: env)
    end

    def token_from_command(section, command)
      @token_mutex.synchronize do
        @token_cache.fetch(command) { @token_cache[command] = run_token_command(section, command) }
      end
    end

    def run_token_command(section, command)
      argv = Shellwords.split(command)
      raise Error, "#{section}.token_command is empty" if argv.empty?

      out, status = Timeout.timeout(TOKEN_COMMAND_TIMEOUT) do
        Open3.capture2(*argv, err: File::NULL, stdin_data: "")
      end
      raise Error, "#{section}.token_command failed (exit #{status.exitstatus})" unless status.success?

      value = out.strip
      raise Error, "#{section}.token_command printed no token" if value.empty?

      value
    rescue Errno::ENOENT, Errno::EACCES
      raise Error, "#{section}.token_command: command not found: #{argv&.first}"
    rescue Timeout::Error
      raise Error, "#{section}.token_command timed out after #{TOKEN_COMMAND_TIMEOUT}s"
    rescue ArgumentError
      raise Error, "#{section}.token_command cannot be parsed"
    end
  end
end
