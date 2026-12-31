# frozen_string_literal: true

require "open3"
require_relative "secret_patterns"

# DeskPreserve: before a desk is torn down, every commit on its HEAD is on an origin ref.
#
# WHY. A teardown removes the worktree and deletes the local branch. A commit that lives
# only there is then unreachable, and git collects it. On 2026-12-28 ten finished desks
# held 46 such commits: a builder committed after the last push, or the pushed branch was
# rewritten, and the task was archived with the tail still local.
#
# THE RULE. Count the commits on HEAD that no origin ref reaches. When there are none,
# nothing is owed. Otherwise push HEAD:
#   - to `refs/heads/<branch>` when origin has no branch of that name;
#   - to the tag `preserved/<slug>` when the name is taken, the desk is detached, or the
#     branch is an integration branch. A tag never moves a branch a PR reads.
# Then ask origin for the ref and compare it with HEAD. Only a matching answer counts.
#
# NEVER: a push to `main`, `master`, `accepted` or `release`; a force push; a dirty tree
# (the teardown's own guards refuse a dirty desk before this runs).
#
# SCAN FIRST. A preserve push publishes commits nobody reviewed, and three of the repos
# are public. Before the push, the lines those commits add are read for key shapes
# (bin/lib/secret_patterns.rb) and their new files for key-file names. A finding refuses
# the push and names the file and the shape, never the value. `DESK_PRESERVE_SECRET_SCAN=off`
# skips the scan for one run, after a person has read the finding and judged it a fixture.
module DeskPreserve
  PROTECTED_BRANCHES = %w[main master accepted release].freeze
  TAG_NAMESPACE = "preserved"
  SCAN_SWITCH = "DESK_PRESERVE_SECRET_SCAN"
  # A new file with one of these names is a key file whatever it holds.
  KEY_FILE_NAME = /\A(?:master\.key|[\w.-]+\.pem|[\w.-]*keypair[\w.-]*\.json|id_(?:rsa|ed25519|ecdsa)|\.netrc)\z/i

  # What preserve! did. `ref` is the origin ref that now holds HEAD (nil when nothing was owed).
  Result = Struct.new(:ok, :count, :ref, :error, keyword_init: true) do
    def ok? = ok
    def pushed? = ok && !ref.nil?
  end

  module_function

  # PURE. The origin ref to push HEAD to. `remote_branch_sha` is the sha origin holds for
  # the branch, or nil when origin has no such branch.
  def target_ref(branch:, slug:, remote_branch_sha:)
    name = branch.to_s
    free = !name.empty? && name != "?" && !PROTECTED_BRANCHES.include?(name) && remote_branch_sha.to_s.empty?
    free ? "refs/heads/#{name}" : tag_ref(slug)
  end

  def tag_ref(slug, suffix = nil)
    clean = slug.to_s.gsub(%r{[^A-Za-z0-9._/-]}, "-")
    clean = "desk" if clean.empty?
    ["refs/tags/#{TAG_NAMESPACE}/#{clean}", suffix].compact.join("-")
  end

  # Commits on HEAD that no origin ref reaches, or nil when git could not say.
  # Tags count only after origin confirmed them, so this reads remote-tracking refs alone.
  def unpreserved_count(dir)
    out, ok = git(dir, "rev-list", "--count", "HEAD", "--not", "--remotes=origin")
    ok && out.match?(/\A\d+\z/) ? out.to_i : nil
  end

  # A remote-tracking ref outlives a branch deleted on origin until a prune. A zero count
  # is believed only when origin, asked now, still holds a branch that reaches HEAD.
  def origin_holds_head?(dir)
    tracked, ok = git(dir, "for-each-ref", "--contains", "HEAD",
                      "--format=%(objectname)\trefs/heads/%(refname:lstrip=3)", "refs/remotes/origin")
    url, found = git(dir, "remote", "get-url", "--push", "origin")
    live, answered = git(dir, "ls-remote", "--heads", found && !url.empty? ? url : "origin")
    ok && answered && !(tracked.lines.map(&:strip) & live.lines.map(&:strip)).empty?
  end

  # The sha origin holds for a ref, "" when it has none, nil when origin did not answer.
  def remote_sha(dir, ref)
    # The PUSH url: the answer must come from the place the push went to.
    url, found = git(dir, "remote", "get-url", "--push", "origin")
    out, ok = git(dir, "ls-remote", found && !url.empty? ? url : "origin", ref)
    return nil unless ok

    out.lines.first.to_s.split(/\s+/).first.to_s
  end

  # Push HEAD to origin when a commit on it is on no origin ref. Never raises.
  def preserve!(dir, slug:)
    count = unpreserved_count(dir)
    return failure("could not count the commits on HEAD that are on no origin ref") if count.nil?
    return Result.new(ok: true, count: 0, ref: nil) if count.zero? && origin_holds_head?(dir)

    head, ok = git(dir, "rev-parse", "HEAD")
    return failure("could not read HEAD", count) unless ok && head.match?(/\A\h{40}\z/)

    branch, = git(dir, "branch", "--show-current")
    remote_branch = branch.empty? ? "" : remote_sha(dir, "refs/heads/#{branch}")
    return failure("origin did not answer for #{branch}", count) if remote_branch.nil?

    found = ENV[SCAN_SWITCH].to_s == "off" ? [] : secret_findings(dir, count)
    return failure("could not read the commits to scan them for keys", count) if found.nil?
    return failure(scan_refusal(found), count) unless found.empty?

    ref = free_ref(dir, target_ref(branch: branch, slug: slug, remote_branch_sha: remote_branch), head, slug)
    return failure("origin did not answer for the #{TAG_NAMESPACE}/ tags", count) if ref.nil?

    _, pushed = git(dir, "push", "origin", "#{head}:#{ref}")
    return failure("push of #{head[0, 10]} to #{ref} was refused", count) unless pushed
    return failure("origin does not show #{ref} at #{head[0, 10]} after the push", count) unless remote_sha(dir, ref) == head

    Result.new(ok: true, count: count, ref: ref)
  end

  # "path: shape" for every key shape the push would publish, or nil when git could not
  # say. The commits are the ones no origin ref reaches; when a stale tracking ref hides
  # them (count zero), every commit that is on no integration branch.
  def secret_findings(dir, count)
    held = PROTECTED_BRANCHES.map { |name| "refs/remotes/origin/#{name}" }.select { |ref| git(dir, "show-ref", "--verify", "-q", ref).last }
    range = count.to_i.positive? ? ["--remotes=origin"] : held
    out, ok = git(dir, "log", "-p", "--no-color", "--no-ext-diff", "--no-textconv", "--format=", "-U0", "HEAD", "--not", *range)
    ok ? diff_findings(out) : nil
  end

  # PURE. The findings in a `git log -p` text: key shapes in added lines, and added key files.
  def diff_findings(diff)
    added = Hash.new { |hash, path| hash[path] = +"" }
    path = nil
    diff.to_s.scrub("").each_line do |line|
      if line.start_with?("+++ ")
        path = line[4..].strip.delete_prefix("b/")
        path = nil if path == "/dev/null"
      elsif path && line.start_with?("+")
        added[path] << line[1..]
      end
    end
    added.flat_map do |file, text|
      shapes = SecretPatterns.findings(text)
      shapes.unshift("key file") if File.basename(file).match?(KEY_FILE_NAME)
      shapes.unshift("env file with a secret") if File.basename(file).match?(/\A\.env/) && SecretPatterns.env_text_secrets?(text)
      shapes.map { |shape| "#{file}: #{shape}" }
    end.uniq.sort
  end

  def scan_refusal(found)
    "the secret scan found #{found.size} key shape(s) in the unpushed commits (#{found.first(5).join("; ")}" \
      "#{found.size > 5 ? "; ..." : ""}) and nothing was pushed. Fix: if a key is real, rotate it " \
      "(`bin/sop credential-rotation`) and remove it from the branch; if it is a test fixture, re-run with #{SCAN_SWITCH}=off"
  end

  # A tag is never moved: when `preserved/<slug>` already holds another commit, the tag
  # takes the short sha as a suffix. nil when origin did not answer.
  def free_ref(dir, ref, head, slug)
    return ref unless ref.start_with?("refs/tags/")

    held = remote_sha(dir, ref)
    return nil if held.nil?

    held.empty? || held == head ? ref : tag_ref(slug, head[0, 10])
  end

  def failure(message, count = nil)
    Result.new(ok: false, count: count, ref: nil, error: message)
  end

  def git(dir, *args)
    out, _err, status = Open3.capture3("git", "-C", dir.to_s, *args)
    [out.strip, status.success?]
  rescue SystemCallError
    ["", false]
  end
end
