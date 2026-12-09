# frozen_string_literal: true

require "fileutils"
require "net/http"
require "json"
require "uri"
require "openssl"
require_relative "../handler"
require_relative "../registry"
require_relative "cache_pruner"

# GitHub handler - lists repositories from a GitHub organization and generates child Import resources
#
# Configuration:
#   import/config/org - GitHub organization name
#   import/config/repoOutputPath - Output path for repository handler results (e.g., "generated/repositories.yaml")
#   import/config/childCacheTime - Cache time for generated child imports (e.g., "1h", "30m")
#   import/config/fallbackTeam - Default team when no contributor match found (propagated to child imports)
#   import/config/botTeam - Team for bot-only repositories (propagated to child imports)
#   import/config/corporateAffixes - Comma-separated corporate username affixes for team matching (propagated to child imports)
#   import/config/defaultVisibility - Default visibility for non-public repos (default: "internal")
#   import/config/cacheRoot - Override for the local git cache root (default: ~/.cache/archsight/git)
#
# Environment:
#   GITHUB_TOKEN - GitHub Personal Access Token (required)
#     Create at: https://github.com/settings/tokens
#     Required scopes: repo (private repos) or public_repo (public only)
#
# Output:
#   Generates Import:Repo:* resources for each repository
#   The repository handler will clone/sync the actual git repositories
#
# Before generating imports, prunes any cache subdirectory under
# cacheRoot/github/<org> that no longer corresponds to a repo returned by
# the API (e.g. a repo that was renamed or deleted), so stale clones don't
# linger and get picked up by later importers.
class Archsight::Import::Handlers::Github < Archsight::Import::Handler
  # generates child imports (see Handler.generates_imports?)
  def self.generates_imports? = true

  include Archsight::Import::Handlers::CachePruner

  PER_PAGE = 100

  def execute
    @org = config("org")
    raise "Missing required config: org" unless @org

    @token = Archsight::UserConfig.token("github", aliases: ["GITHUB_TOKEN"])
    raise "Missing token: set GITHUB_TOKEN, ARCHSIGHT_GITHUB_TOKEN or github.token / github.token_command in the user config" unless @token

    @repo_output_path = config("repoOutputPath")
    @child_cache_time = config("childCacheTime")
    @default_visibility = config("defaultVisibility", default: "internal")
    cache_root = Archsight::Import.cache_root(config("cacheRoot"))
    @target_dir = File.join(cache_root, "github", @org)

    # Fetch all repositories with pagination
    progress.update("Fetching repositories from #{@org}")
    repos = fetch_all_repos

    if repos.empty?
      progress.warn("No repositories found in #{@org}")
      return
    end

    prune_stale_cache_entries(@target_dir, repos.map { |r| r["name"] })

    # Generate Import resources for each repository
    progress.update("Generating #{repos.size} import resources")
    generate_repository_imports(repos)

    write_generates_meta
  end

  private

  def fetch_all_repos
    all_repos = []
    page = 1

    loop do
      progress.update("Fetching repositories (page #{page})")
      batch = fetch_repos_page(page)
      break if batch.empty?

      all_repos.concat(batch)
      progress.update("Fetched #{all_repos.size} repositories")
      break if batch.size < PER_PAGE

      page += 1
    end

    all_repos
  end

  def fetch_repos_page(page)
    data = make_request("/orgs/#{@org}/repos", per_page: PER_PAGE, page: page)

    # Transform API response to match expected format
    data.map do |repo|
      {
        "name" => repo["name"],
        "isArchived" => repo["archived"],
        "visibility" => repo["visibility"],
        "sshUrl" => repo["ssh_url"],
        "url" => repo["html_url"]
      }
    end
  end

  def make_request(path, params = {})
    uri = URI("https://api.github.com#{path}")
    uri.query = URI.encode_www_form(params) unless params.empty?

    http = Net::HTTP.new(uri.host, uri.port)
    http.use_ssl = true

    request = Net::HTTP::Get.new(uri)
    request["Authorization"] = "Bearer #{@token}"
    request["Accept"] = "application/vnd.github+json"
    request["X-GitHub-Api-Version"] = "2022-11-28"

    response = http.request(request)
    handle_response(response)
  end

  def handle_response(response)
    case response
    when Net::HTTPSuccess
      JSON.parse(response.body)
    when Net::HTTPUnauthorized
      raise "GitHub API error: 401 Unauthorized - Invalid or expired GITHUB_TOKEN"
    when Net::HTTPForbidden
      if response["X-RateLimit-Remaining"] == "0"
        reset_time = Time.at(response["X-RateLimit-Reset"].to_i)
        raise "GitHub API error: 403 Rate limit exceeded. Resets at #{reset_time}"
      end
      raise "GitHub API error: 403 Forbidden - Check token permissions"
    when Net::HTTPNotFound
      raise "GitHub API error: 404 Not Found - Organization '#{@org}' not found or not accessible"
    else
      raise "GitHub API error: #{response.code} #{response.message}"
    end
  end

  def generate_repository_imports(repos)
    yaml_documents = repos.map do |repo|
      repo_name = repo["name"]
      repo_path = File.join(@target_dir, repo_name)
      visibility = (repo["visibility"] || "private").downcase
      git_url = repo["sshUrl"] || repo["url"]

      # Build annotations for child import
      child_annotations = {}
      child_annotations["import/outputPath"] = @repo_output_path if @repo_output_path
      child_annotations["import/cacheTime"] = @child_cache_time if @child_cache_time

      child_config = {
        "path" => repo_path,
        "gitUrl" => git_url,
        "archived" => repo["isArchived"].to_s,
        "visibility" => visibility == "public" ? "open-source" : @default_visibility
      }
      child_config["fallbackTeam"] = config("fallbackTeam") if config("fallbackTeam")
      child_config["botTeam"] = config("botTeam") if config("botTeam")
      child_config["corporateAffixes"] = config("corporateAffixes") if config("corporateAffixes")
      child_config["gitService"] = config("gitService", default: "Git:Github")

      import_yaml(
        name: "Import:Repo:github:#{@org}:#{repo_name}",
        handler: "repository",
        config: child_config,
        annotations: child_annotations
      )
    end

    # Add self-marker with generated/at for caching
    yaml_documents << self_marker

    # Write all imports to a single file with --- separators
    yaml_content = yaml_documents.map { |doc| YAML.dump(doc) }.join("\n")
    write_yaml(yaml_content)
  end
end

Archsight::Import::Registry.register("github", Archsight::Import::Handlers::Github)
