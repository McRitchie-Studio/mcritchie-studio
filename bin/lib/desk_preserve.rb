# frozen_string_literal: true

require "open3"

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
module DeskPreserve
  PROTECTED_BRANCHES = %w[main master accepted release].freeze
  TAG_NAMESPACE = "preserved"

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

    ref = free_ref(dir, target_ref(branch: branch, slug: slug, remote_branch_sha: remote_branch), head, slug)
    return failure("origin did not answer for the #{TAG_NAMESPACE}/ tags", count) if ref.nil?

    _, pushed = git(dir, "push", "origin", "#{head}:#{ref}")
    return failure("push of #{head[0, 10]} to #{ref} was refused", count) unless pushed
    return failure("origin does not show #{ref} at #{head[0, 10]} after the push", count) unless remote_sha(dir, ref) == head

    Result.new(ok: true, count: count, ref: ref)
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
