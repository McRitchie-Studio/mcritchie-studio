# frozen_string_literal: true

require "yaml"

# ToolRegistry: config/tools.yml as data. Each tool belongs to one soul and
# carries one scope, one app, its endpoints and a session lifetime. The hub mints
# a tooling session only for a tool here (AgentSession.mint_tool!), and
# bin/tool-session reads it to name the fix on a refusal.
#
# Plain Ruby, no Rails: bin/ requires it from the tooling tree.
module ToolRegistry
  PATH = File.expand_path("../config/tools.yml", __dir__)
  MAX_TTL = 3600
  UNITS = { "s" => 1, "m" => 60, "h" => 3600 }.freeze
  NAME = /\A[a-z][a-z0-9-]*\z/.freeze
  SCOPE = /\A[a-z][a-z0-9_-]*:[a-z][a-z0-9_]*\z/.freeze

  class Invalid < StandardError; end

  Tool = Struct.new(:name, :soul, :scope, :app, :endpoints, :ttl, keyword_init: true) do
    # "1 hour", "30 minutes": the last part of a session's label.
    def ttl_words
      return "#{ttl / 3600} hour#{'s' unless ttl == 3600}" if (ttl % 3600).zero?
      return "#{ttl / 60} minutes" if (ttl % 60).zero?

      "#{ttl} seconds"
    end
  end

  module_function

  # { name => Tool }, validated. `path` is for tests.
  def load(path = PATH)
    data = YAML.safe_load(File.read(path)) || {}
    tools = data["tools"]
    raise Invalid, "tool registry: `tools` is not a map in #{path}" unless tools.is_a?(Hash)

    tools.to_h { |name, row| [name.to_s, build(name.to_s, row)] }
  end

  def all
    @all ||= load
  end

  def reset!
    @all = nil
  end

  def find(name)
    all[name.to_s]
  end

  # The tool, when `soul` owns it; nil for an unknown tool or another soul's.
  def for_soul(soul, name)
    tool = find(name)
    tool if tool && tool.soul == soul.to_s
  end

  def souls
    all.values.map(&:soul).uniq
  end

  def seconds(value, name)
    match = /\A(\d+)\s*([smh])\z/.match(value.to_s.strip)
    raise Invalid, "tool registry: #{name}.ttl #{value.inspect} is not a duration (5m, 30m, 1h)" unless match

    ttl = match[1].to_i * UNITS.fetch(match[2])
    raise Invalid, "tool registry: #{name}.ttl is #{value}; a tooling session lasts 1h at most" unless ttl.between?(1, MAX_TTL)

    ttl
  end

  def build(name, row)
    raise Invalid, "tool registry: #{name.inspect} is not a tool name (lower case, digits, dashes)" unless NAME.match?(name)
    raise Invalid, "tool registry: #{name} is not a map" unless row.is_a?(Hash)

    %w[soul scope app].each do |key|
      raise Invalid, "tool registry: #{name} names no `#{key}`" if row[key].to_s.strip.empty?
    end
    raise Invalid, "tool registry: #{name}.scope #{row['scope'].inspect} is not `<area>:<what>`" unless SCOPE.match?(row["scope"].to_s)

    endpoints = Array(row["endpoints"]).map(&:to_s)
    raise Invalid, "tool registry: #{name} names no `endpoints`" if endpoints.empty?

    Tool.new(name: name, soul: row["soul"].to_s, scope: row["scope"].to_s, app: row["app"].to_s,
             endpoints: endpoints.freeze, ttl: seconds(row["ttl"], name)).freeze
  end
end
