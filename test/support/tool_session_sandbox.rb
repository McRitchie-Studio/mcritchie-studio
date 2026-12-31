# frozen_string_literal: true

require "json"
require "yaml"
require "tmpdir"
require "fileutils"

# A sandbox for the bin/ tooling-session tests: a tmpdir secret cache, a soul
# secret set that puts hank's root key in another account's vault, a profile file
# that exports that account's FAKE token, and a stub `op` that keeps one item in a
# file. Nothing here reads 1Password or the operator's real folders.
module ToolSessionSandbox
  FAKE_ROOT_KEY = "mtrk_FAKE-root-key-not-a-secret"
  FAKE_ACCOUNT_TOKEN = "fake-cw-service-account-token"
  ITEM = "CW Studio Tooling Key"

  def sandbox_setup
    @saved_tokens = ENV.to_h.select { |k, _| k.include?("TOKEN") }
    @saved_tokens.each_key { |k| ENV.delete(k) }
    OpMeter.reset_hang!
    @root = Dir.mktmpdir("tool-session")
    @op_log = File.join(@root, "op-calls.log")
    @item_file = File.join(@root, "op-item.txt")
    @profile = File.join(@root, "zprofile.cw")
    File.write(@profile, "# comment\nexport OP_CW_SERVICE_ACCOUNT_TOKEN=\"#{FAKE_ACCOUNT_TOKEN}\"\n")
    @sets = File.join(@root, "sets.yml")
    File.write(@sets, YAML.dump("souls" => {
      "hank" => { "service_account" => { "token_env" => "OP_SERVICE_ACCOUNT_TOKEN_HANK" }, "items" => [],
                  "tool_root_key" => { "item" => ITEM, "field" => "credential", "account" => "Commercial Welding",
                                       "vault" => "Dev", "token_env" => "OP_CW_SERVICE_ACCOUNT_TOKEN",
                                       "profile" => @profile, "note" => "A test note." } },
      "mack" => { "items" => [] }
    }))
  end

  def sandbox_teardown
    FileUtils.rm_rf(@root)
    @saved_tokens.each { |k, v| ENV[k] = v }
  end

  # The stub `op`. It logs its ARGUMENTS and whether the token was the fake
  # account's (never a value), serves `item get` from the item file, and stores
  # what `item create` and `item edit` receive on stdin.
  def stub_op(mode = :answering)
    path = File.join(@root, "op")
    File.write(path, <<~RUBY)
      #!#{RbConfig.ruby}
      require "json"
      who = ENV["OP_SERVICE_ACCOUNT_TOKEN"] == #{FAKE_ACCOUNT_TOKEN.inspect} ? "cw-fake" : "other"
      File.open(#{@op_log.inspect}, "a") { |f| f.puts(ARGV.join(" ") + " token=" + who) }
      exit 1 unless who == "cw-fake"
      exit 1 if #{mode.inspect} == :refusing
      store = #{@item_file.inspect}
      case ARGV[1]
      when "get"
        exit 1 unless File.exist?(store)
        puts JSON.generate("title" => #{ITEM.inspect}, "fields" => [
          { "id" => "credential", "label" => "credential", "type" => "CONCEALED", "value" => File.read(store) },
          { "id" => "notesPlain", "label" => "notesPlain", "value" => "kept note" }])
      when "create", "edit"
        exit 1 if ARGV[1] == "create" && File.exist?(store)
        doc = JSON.parse($stdin.read)
        File.write(store, doc["fields"].find { |f| f["label"] == "credential" }["value"])
        File.write(store + ".fields", doc["fields"].map { |f| f["label"] }.join(","))
      end
    RUBY
    File.chmod(0o755, path)
    path
  end

  def sandbox_env(op_bin = stub_op, extra = {})
    { "CLAUDE_PROJECTS_DIR" => @root, "TASK_USAGE_SANDBOX" => "1", "SECRET_OP_BIN" => op_bin,
      "MCR_SOUL_SECRET_SETS" => @sets, "MCR_OP_READS_LOG" => File.join(@root, "op-reads.log"),
      "MCR_OP_DEADLINE" => "5", "MCR_SECRET_CACHE_DIR" => nil,
      "TOOL_SESSION_HUB_URL" => "https://hub.test" }.merge(extra)
  end

  def op_calls
    File.exist?(@op_log) ? File.read(@op_log).lines.map(&:chomp) : []
  end

  def filed_key
    File.exist?(@item_file) ? File.read(@item_file) : nil
  end

  # Every file the tooling wrote, except the one that holds a value by design (the
  # kept session). The stub, its item store and the profile are the test's own.
  def every_other_file_text
    Dir.glob(File.join(@root, "**", "*"), File::FNM_DOTMATCH).select { |f| File.file?(f) }
       .reject { |f| f.start_with?(@item_file) || File.basename(f).start_with?("tool-session.") }
       .reject { |f| [ @profile, File.join(@root, "op") ].include?(f) }
       .map { |f| File.read(f) }.join("\n")
  end
end
