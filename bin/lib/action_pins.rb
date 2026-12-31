# frozen_string_literal: true

require "open3"

# ActionPins: read and move the GitHub Actions SHA pins under .github
# (bin/action-pins). Every third-party action is pinned by commit SHA with a
# `# v1.2.3` comment (guard: test/lib/workflow_action_pin_test.rb). Scheduled
# Dependabot is off by Alex McRitchie's ruling of 2026-11-10, so nothing moves a
# pin on a calendar: the dependency-update SOP runs this when a trigger asks.
#
# A pin line is `uses: owner/repo[/path]@<40 hex> # v1.2.3 [note]`. `bump` moves
# every line of one action to one tag: the SHA and the version in the comment
# change together, and a trailing note is kept. Same-org workflows, `./` paths
# and `docker://` images are never touched.
module ActionPins
  GLOB = ".github/**/*.{yml,yaml}"
  PIN = %r{^(?<head>\s*(?:-\s*)?uses:\s*["']?)(?<action>[\w.-]+/[\w.-]+)(?<path>/[^@\s"']+)?@(?<sha>\h{40})(?<quote>["']?)(?<gap>\s*)(?:#\s*(?<version>v\d+(?:\.\d+)*)(?<note>.*))?$}
  TAG = /\Av\d+(?:\.\d+)*\z/
  ACTION = %r{\A[\w.-]+/[\w.-]+\z}

  class Error < StandardError; end

  Pin = Struct.new(:file, :line, :action, :path, :sha, :version, keyword_init: true)

  module_function

  def files(root)
    Dir[File.join(root, GLOB)].sort
  end

  # Every SHA pin under +root+, in file and line order.
  def pins(root)
    files(root).flat_map do |file|
      File.read(file).each_line.with_index(1).filter_map do |text, number|
        next unless (m = text.match(PIN))

        Pin.new(file: file.delete_prefix("#{root}/"), line: number, action: m[:action], path: m[:path].to_s,
                sha: m[:sha].downcase, version: m[:version])
      end
    end
  end

  # { "owner/repo" => { [sha, version] => count } }: what `list` prints.
  def summary(root)
    pins(root).group_by(&:action).transform_values { |rows| rows.map { |p| [p.sha, p.version] }.tally }
  end

  # The commit +tag+ names in +action+'s repo: the peeled line (`^{}`) of an
  # annotated tag, else the tag's own line. +ls_remote+ is the seam for tests:
  # ->(url, *patterns) { "<sha>\trefs/tags/v1\n..." }.
  def resolve(action, tag, ls_remote: method(:git_ls_remote))
    raise Error, "#{action.inspect} is not an owner/repo" unless ACTION.match?(action)
    raise Error, "#{tag.inspect} is not a release tag (v1, v1.2, v1.2.3)" unless TAG.match?(tag)

    rows = ls_remote.call("https://github.com/#{action}", "refs/tags/#{tag}", "refs/tags/#{tag}^{}")
                    .each_line.filter_map { |row| row.strip.split(/\s+/, 2) if row.match?(/\A\h{40}\s/) }.to_h(&:reverse)
    sha = rows["refs/tags/#{tag}^{}"] || rows["refs/tags/#{tag}"]
    raise Error, "#{action} has no tag #{tag}" unless sha

    sha.downcase
  end

  # The newest full release tag (vX.Y.Z) of +action+, or nil.
  def latest(action, ls_remote: method(:git_ls_remote))
    ls_remote.call("https://github.com/#{action}", "refs/tags/v*").each_line
             .filter_map { |row| row[%r{refs/tags/(v\d+\.\d+\.\d+)(?:\^\{\})?\s*\z}, 1] }
             .uniq.max_by { |tag| tag.delete_prefix("v").split(".").map(&:to_i) }
  end

  # Move every pin of +action+ under +root+ to +sha+ and +tag+. Returns the
  # changed pins as they now read; writes nothing with write: false.
  def bump(root, action, tag:, sha:, write: true)
    raise Error, "#{sha.inspect} is not a 40-character commit SHA" unless sha.match?(/\A\h{40}\z/)
    raise Error, "#{tag.inspect} is not a release tag (v1, v1.2, v1.2.3)" unless TAG.match?(tag)

    changed = []
    files(root).each do |file|
      number = 0
      text = File.read(file).each_line.map do |line|
        number += 1
        m = line.match(PIN)
        next line unless m && m[:action].casecmp?(action) && (m[:sha].downcase != sha || m[:version] != tag)

        changed << Pin.new(file: file.delete_prefix("#{root}/"), line: number, action: m[:action], path: m[:path].to_s,
                           sha: sha, version: tag)
        "#{m[:head]}#{m[:action]}#{m[:path]}@#{sha}#{m[:quote]} # #{tag}#{m[:note].to_s.rstrip}#{line[/\r?\n\z/]}"
      end.join
      File.write(file, text) if write && changed.any? { |pin| pin.file == file.delete_prefix("#{root}/") }
    end
    changed
  end

  def git_ls_remote(url, *patterns)
    out, err, status = Open3.capture3({ "GIT_TERMINAL_PROMPT" => "0" }, "git", "ls-remote", "--tags", url, *patterns)
    raise Error, "git ls-remote #{url} failed: #{err.strip.lines.last.to_s.strip}" unless status.success?

    out
  end
end
