# frozen_string_literal: true

require_relative "test_helper"
require "tmpdir"

class UserConfigTokenTest < Minitest::Test
  def with_file(yaml)
    Dir.mktmpdir do |dir|
      file = File.join(dir, "a.yaml")
      File.write(file, yaml)
      yield file
    end
  end

  def test_env_alias_wins_over_file
    with_file("github:\n  token: from-file\n") do |file|
      assert_equal "from-env", Archsight::UserConfig.token("github", aliases: ["GITHUB_TOKEN"], env: { "GITHUB_TOKEN" => "from-env" }, path: file)
    end
  end

  def test_token_from_file
    with_file("github:\n  token: from-file\n") do |file|
      assert_equal "from-file", Archsight::UserConfig.token("github", env: {}, path: file)
    end
  end

  def test_token_from_command
    with_file("github:\n  token_command: echo cmd-token\n") do |file|
      assert_equal "cmd-token", Archsight::UserConfig.token("github", env: {}, path: file)
    end
  end

  def test_failing_command_names_no_output
    with_file("github:\n  token_command: \"false\"\n") do |file|
      err = assert_raises(Archsight::UserConfig::Error) { Archsight::UserConfig.token("github", env: {}, path: file) }
      assert_match(/token_command failed/, err.message)
    end
  end

  def test_missing_command
    with_file("github:\n  token_command: no-such-cmd-xyz\n") do |file|
      assert_raises(Archsight::UserConfig::Error) { Archsight::UserConfig.token("github", env: {}, path: file) }
    end
  end

  def test_nil_without_anything
    assert_nil Archsight::UserConfig.token("github", env: {}, path: "/nonexistent.yaml")
  end
end
