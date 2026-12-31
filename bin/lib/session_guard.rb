# frozen_string_literal: true

require "shellwords"
require "open3"
require_relative "secret_patterns"

# SessionGuard: the two things an agent session may not do by hand.
#
#   1. Print a key file. The shell profiles that hold the 1Password tokens, `~/.netrc`,
#      the secret cache, CLI credential stores, Rails master keys, program keypairs, and
#      a `.env` file that holds a secret.
#   2. `git push` to `main` (or `master`) of a pipeline repo, or of a Heroku remote.
#      Production moves only through the release tooling, which pushes from inside its
#      own process and is never seen here.
#
# bin/session-guard feeds it one PreToolUse event. `decide` answers nil (allow) or a
# Refusal whose `message` is one line: what was refused, why, and the fix.
#
# IT IS A SEATBELT. It reads the command an agent typed, so it stops the accident and the
# plain injected instruction. A command built to hide its target (a variable, an encoded
# string) passes. Branch protection and vault lanes are the hard controls.
#
# WHEN UNSURE, ALLOW. A guard that blocks normal work in every session is worse than none.
module SessionGuard
  Refusal = Struct.new(:rule, :message, keyword_init: true)

  PROTECTED_BRANCHES = %w[main master].freeze
  # A repo whose origin has this branch walks accepted -> release -> main.
  PIPELINE_REF = "refs/remotes/origin/accepted"

  # Commands that print or copy a whole file.
  DUMPERS = %w[cat bat less more head tail nl tac xxd od hexdump strings base64 sort uniq open].freeze
  COPIERS = %w[cp scp rsync].freeze
  # Commands that print the lines a pattern or script picks.
  PICKERS = %w[grep egrep fgrep rg ag ack sed awk gawk cut jq yq].freeze
  GREPS = %w[grep egrep fgrep rg ag ack].freeze
  INTERPRETERS = %w[ruby python python3 node perl php osascript].freeze
  SHELLS = %w[bash sh zsh].freeze
  # Words that may stand before the real command.
  WRAPPERS = %w[sudo command builtin exec time nohup env noglob then do else ! {].freeze
  # A picker that prints no line of the file.
  QUIET_GREP_FLAGS = /\A-[a-zA-Z]*[cqlL][a-zA-Z]*\z|\A--(?:count|quiet|silent|files-with-matches|files-without-match)\z/

  # Key-file literals an inline script would name.
  SCRIPT_LITERALS = %r{\.zprofile(?![\w-])|\.netrc\b|\.config/op/|\.config/solana/id\.json|
                       \.config/gh/hosts\.yml|-keypair\.json|master\.key\b}x

  SSH_PUBLIC = /\A(?:.*\.pub|known_hosts.*|config|authorized_keys)\z/
  KEY_FOLDER = %r{/(?:\.ssh|\.config|\.mcritchie|\.aws|keys|\.keys|keypairs|secrets|\.secrets|private_keys)/}
  VENDORED = %r{/(?:node_modules|vendor|gems|\.bundle)/}

  module_function

  # nil to allow, or a Refusal. `event` is the PreToolUse JSON, parsed.
  def decide(event, home: Dir.home)
    input = event["tool_input"].is_a?(Hash) ? event["tool_input"] : {}
    cwd = event["cwd"].to_s.empty? ? Dir.pwd : event["cwd"].to_s
    ctx = { home: home.to_s.chomp("/"), cwd: cwd }

    case event["tool_name"].to_s
    when "Read", "Edit" then file_tool_refusal(event["tool_name"], input["file_path"], ctx)
    when "Grep" then grep_tool_refusal(input, ctx)
    when "Bash" then bash_refusal(input["command"].to_s, ctx)
    end
  end

  # ── Key files ────────────────────────────────────────────────────────────

  # [:hard, label] for a file whose content is always a secret, [:soft, label] for a
  # `.env` file that holds one, nil for every other path.
  def key_file(raw, ctx)
    path = expand(raw, ctx)
    return nil if path.nil?

    label = hard_label(path, ctx[:home])
    return [:hard, label] if label
    return [:soft, "an env file that holds a secret"] if env_file_with_secrets?(path)

    nil
  end

  def expand(raw, ctx)
    text = raw.to_s.strip
    return nil if text.empty? || text.include?("\0")

    text = text.sub(/\A(?:\$HOME|\$\{HOME\}|~)(?=\/|\z)/, ctx[:home])
    File.expand_path(text, ctx[:cwd])
  rescue ArgumentError
    nil
  end

  def hard_label(path, home)
    base = File.basename(path)
    if path.start_with?("#{home}/")
      rel = path.delete_prefix("#{home}/")
      return "a shell profile that holds a 1Password token" if rel.match?(/\A\.zprofile(?:\..+)?\z/)
      return "the netrc credential file" if rel == ".netrc"
      return "the 1Password CLI store" if rel.start_with?(".config/op/")
      return "the GitHub CLI token file" if rel == ".config/gh/hosts.yml"
      return "a Solana keypair" if rel.match?(%r{\A\.config/solana/.*\.json\z})
      return "a cloud credential file" if rel.match?(%r{\A(?:\.aws/credentials|\.config/rclone/rclone\.conf|\.clasprc\.json|\.codex/auth\.json)\z})
      return "a cloud credential file" if rel.match?(%r{\A\.config/gcloud/.*(?:credential|token)}i)
      return "an SSH private key" if rel.start_with?(".ssh/") && !base.match?(SSH_PUBLIC)
    end
    return "the secret cache" if path.include?("/#{cache_folder}/")
    return nil if path.match?(VENDORED)
    return "a Rails master key" if base == "master.key" || path.match?(%r{/config/credentials/[^/]+\.key\z})
    return "a program keypair" if base.match?(/keypair.*\.json\z/i) && (path.include?("/target/deploy/") || path.match?(KEY_FOLDER))
    return "a private key file" if base.end_with?(".pem") && path.match?(KEY_FOLDER)

    nil
  end

  # A `.env` file is guarded only when it holds a real secret, so an example file and a
  # ports-only file stay readable. The guard reads the file; it never prints it.
  def env_file_with_secrets?(path)
    return false unless File.basename(path).match?(/\A\.env(?:\..+)?\z/)
    return false unless File.file?(path) && File.size(path) <= 512 * 1024

    SecretPatterns.env_text_secrets?(File.read(path))
  rescue SystemCallError, IOError
    false
  end

  # The secret cache's folder name, spelled in this one private place. The guard only
  # matches it against a path an agent typed: it builds no path and opens nothing there
  # (test/lib/state_store_containment_test.rb holds every file that names the store).
  def cache_folder = ".secret-cache"
  private_class_method :cache_folder

  def file_tool_refusal(tool, raw, ctx)
    kind, label = key_file(raw, ctx)
    # An Edit prints nothing, and its own Read was already refused; only a hard file is closed to it.
    return nil if kind.nil? || (tool == "Edit" && kind == :soft)

    key_refusal("#{tool} of #{raw}", kind, label)
  end

  # The Grep tool prints matching lines unless it is asked for file names or a count.
  def grep_tool_refusal(input, ctx)
    kind, label = key_file(input["path"], ctx)
    return nil if kind.nil? || %w[files_with_matches count].include?(input["output_mode"].to_s)
    return nil if kind == :soft && !secret_pattern?([input["pattern"].to_s])

    key_refusal("Grep of #{input["path"]}", kind, label)
  end

  def key_refusal(what, kind, label)
    fix =
      if kind == :hard
        "Fix: never print it. Load a profile with `source <file>`; read one secret with `bin/secret get <name>`; check it exists with `ls -l`."
      else
        "Fix: read one plain setting with `grep '^PORT=' <file>`, or list the names with `cut -d= -f1 <file>`."
      end
    Refusal.new(rule: "key-file", message: "session-guard refused #{what}: it is #{label}. #{fix}")
  end

  # ── Bash ─────────────────────────────────────────────────────────────────

  def bash_refusal(command, ctx)
    ctx = ctx.dup
    segments(command).each do |segment|
      words = strip_wrappers(tokens(segment))
      next if words.empty?

      verb = File.basename(words.first)
      if verb == "cd" && words[1]
        ctx[:cwd] = expand(words[1], ctx) || ctx[:cwd]
        next
      end
      refusal = segment_refusal(verb, words.drop(1), ctx)
      return refusal if refusal
    end
    nil
  end

  def segment_refusal(verb, args, ctx)
    if SHELLS.include?(verb) && (at = args.index { |arg| arg.match?(/\A-[a-z]*c\z/) }) && args[at + 1]
      return bash_refusal(args[at + 1], ctx)
    end
    return push_refusal(args, ctx) if verb == "git"
    return script_refusal(verb, args) if INTERPRETERS.include?(verb)

    redirect_refusal(args, ctx) || reader_refusal(verb, args, ctx)
  end

  # `< file` hands the file to whatever command reads stdin.
  def redirect_refusal(args, ctx)
    args.each_with_index do |arg, at|
      file = arg == "<" ? args[at + 1] : arg[/\A<(?![<(&])(.+)/, 1]
      kind, label = file && key_file(file, ctx)
      return key_refusal("a redirect from #{file}", kind, label) if kind
    end
    nil
  end

  def reader_refusal(verb, args, ctx)
    dumper = DUMPERS.include?(verb)
    picker = PICKERS.include?(verb)
    copier = COPIERS.include?(verb)
    return nil unless dumper || picker || copier
    return nil if GREPS.include?(verb) && args.any? { |arg| arg.match?(QUIET_GREP_FLAGS) }

    plain = args.reject { |arg| arg.start_with?("-") }
    # The first plain word of a picker is its pattern or script, not a file.
    files = picker && verb != "cut" ? plain.drop(1) : plain
    files.each do |file|
      paths(file, ctx).each do |path|
        kind, label = key_file(path, ctx)
        next if kind.nil?
        next if kind == :soft && (copier || (picker && plain_pick?(verb, args - [file])))

        return key_refusal("`#{verb}` of #{file}", kind, label)
      end
    end
    nil
  end

  # On an env file that holds a secret, three picks print no secret: a grep for a plain
  # name, the names column, and an edit in place.
  def plain_pick?(verb, words)
    return !words.intersect?(%w[-v --invert-match]) && !secret_pattern?(words) if GREPS.include?(verb)
    return words.join(" ").match?(/-f\s*1(?:\s|\z)/) if verb == "cut"

    verb == "sed" && words.any? { |word| word.match?(/\A-i|\A--in-place/) }
  end

  # A word with a glob stands for every file it matches.
  def paths(word, ctx)
    return [word] unless word.match?(/[*?\[]/)

    full = expand(word, ctx)
    full ? Dir.glob(full, File::FNM_DOTMATCH).first(200) : []
  rescue SystemCallError
    [] # a folder macOS will not list (TemporaryItems) is not a key file; keep reading the rest
  end

  # True when a grep pattern asks for a secret, or for every line.
  def secret_pattern?(words)
    picks = words.reject { |word| word.start_with?("-") && !word.match?(/\A-e/) }
    return true if picks.any? { |word| word.match?(SecretPatterns::SECRET_NAME) || word.match?(/(?<![A-Z_])KEY/i) }

    picks.empty? || picks.any? { |word| word.match?(/\A(?:|\.|\.\*|\^|=|\$|\.\+)\z/) }
  end

  # An inline script that names a key file reads it.
  def script_refusal(verb, args)
    code = args.each_cons(2).select { |flag, _| flag.match?(/\A-[a-zA-Z]*[ecr]\z/) }.map(&:last).join("\n")
    return nil unless (code.match?(SCRIPT_LITERALS) || code.include?("#{cache_folder}/")) && code.match?(/read|open|cat|slurp|load|IO\b|File|fs\./i)

    Refusal.new(rule: "key-file", message: "session-guard refused an inline `#{verb}` script: it names a key file. " \
                                           "Fix: never print it. Read one secret with `bin/secret get <name>`.")
  end

  # ── git push ─────────────────────────────────────────────────────────────

  VALUE_FLAGS = %w[-o --push-option --repo --receive-pack --exec].freeze

  def push_refusal(args, ctx)
    dir = ctx[:cwd]
    rest = args.dup
    while (word = rest.first) && word.start_with?("-")
      rest.shift
      value = %w[-C -c --git-dir --work-tree --namespace --exec-path].include?(word) ? rest.shift : nil
      dir = expand(value, { cwd: dir, home: ctx[:home] }) || dir if word == "-C" && value
    end
    return nil unless rest.shift == "push"

    flags, plain = [], []
    until rest.empty?
      word = rest.shift
      if word.start_with?("-")
        flags << word
        rest.shift if VALUE_FLAGS.include?(word)
      else
        plain << word
      end
    end
    remote, *refspecs = plain
    target = push_target(flags, refspecs, dir)
    return nil if target.nil?

    explicit = target != :current
    branch = explicit ? target : current_branch(dir)
    return nil unless PROTECTED_BRANCHES.include?(branch)
    return nil unless guarded_remote?(dir, remote, unknown: explicit)

    Refusal.new(rule: "push-main", message: "session-guard refused a `git push` to #{branch}: production moves only through the " \
                                            "release tooling. Fix: push your task branch and open a PR into `accepted` with " \
                                            "`bin/submit <task-slug>`; a ship is `bin/release ship`, in the deploy lane.")
  end

  # The protected branch a push names, :current when it names none, nil when it cannot
  # reach a branch at all.
  def push_target(flags, refspecs, dir)
    return "main" if flags.intersect?(%w[--all --mirror --branches])

    targets = refspecs.map do |spec|
      dst = spec.delete_prefix("+").split(":", 2).last.to_s
      dst = current_branch(dir).to_s if %w[HEAD @].include?(dst)
      dst.delete_prefix("refs/heads/")
    end
    hit = targets.find { |name| PROTECTED_BRANCHES.include?(name) }
    return hit if hit
    return nil unless refspecs.empty?

    flags.include?("--tags") ? nil : :current
  end

  def current_branch(dir)
    out, ok = git(dir, "symbolic-ref", "--short", "-q", "HEAD")
    ok ? out : nil
  end

  # A pipeline repo, or a Heroku remote (a push there is a deploy). `unknown` is the
  # answer when git cannot read the folder: refuse a push that names main, allow one
  # that only might reach it.
  def guarded_remote?(dir, remote, unknown:)
    _, repo = git(dir, "rev-parse", "--git-dir")
    return unknown unless repo
    return true if remote.to_s.match?(/heroku/i)

    url, = git(dir, "remote", "get-url", "--push", remote.to_s.empty? ? "origin" : remote.to_s)
    return true if url.match?(/heroku/i)

    _, pipeline = git(dir, "show-ref", "--verify", "-q", PIPELINE_REF)
    pipeline
  end

  def git(dir, *args)
    out, _err, status = Open3.capture3("git", "-C", dir.to_s, *args)
    [out.strip, status.success?]
  rescue SystemCallError
    ["", false]
  end

  # ── Command reading ──────────────────────────────────────────────────────

  # A heredoc body is text handed to a command, not a command: a doc or a commit message
  # that quotes `cat ~/.netrc` must not be refused.
  HEREDOC = /<<-?\s*(['"]?)([A-Za-z_]\w*)\1.*?^\s*\2\s*$/m

  # The simple commands of a line: split on `;`, `&`, `|` and newlines outside quotes,
  # plus the inside of each `$(...)` and backtick pair.
  def segments(command)
    command = command.to_s.gsub(HEREDOC, "")
    out = []
    current = +""
    quote = nil
    chars = command.to_s.chars
    at = 0
    while at < chars.length
      char = chars[at]
      if quote
        quote = nil if char == quote
        current << char
      elsif char == "\\"
        current << char << chars[at + 1].to_s
        at += 1
      elsif ["'", '"'].include?(char)
        quote = char
        current << char
      elsif [";", "&", "|", "\n", "(", ")", "`"].include?(char) && !(char == "&" && [">", "<"].include?(chars[at - 1]))
        out << current
        current = +""
      else
        current << char
      end
      at += 1
    end
    out << current
    nested = command.to_s.scan(/\$\(([^()]*)\)|`([^`]*)`/).flatten.compact
    (out + nested.flat_map { |inner| segments(inner) }).map(&:strip).reject(&:empty?).uniq
  end

  def tokens(segment)
    Shellwords.split(segment)
  rescue ArgumentError
    segment.split
  end

  def strip_wrappers(words)
    words = words.dup
    words.shift while words.first && (WRAPPERS.include?(words.first) || words.first.match?(/\A[A-Za-z_][A-Za-z0-9_]*=/))
    words
  end
end
