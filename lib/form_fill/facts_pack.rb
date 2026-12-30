# frozen_string_literal: true

require "yaml"
require "json"
require "date"

module FormFill
  # The facts the planner may use: a small YAML or JSON file, kept OUTSIDE this
  # repository (it is public; a pack holds real company facts).
  #
  #   applicant: Example Fabrication LLC   # who is applying (form-fill.md §2)
  #   audience: [office_admin]             # who may see a fact that names no audience
  #   facts:
  #     - key: legal_name                  # short, unique; a fill cites it as its source
  #       value: Example Fabrication LLC
  #       as_of: 2026-11-01
  #       source: Articles of organization
  #       audience: [office_admin, owner]  # optional
  #       note: optional, e.g. a conflict the History column records
  #
  # A fact is one answer. A new answer from a person (the office admin in the
  # chat) is recorded as one more fact, with that person as its source, and the
  # plan is run again.
  class FactsPack
    Fact = Struct.new(:key, :value, :as_of, :source, :audience, :note, keyword_init: true) do
      def to_h = { "key" => key, "value" => value, "as_of" => as_of, "source" => source, "note" => note }.compact
    end

    KEY = /\A[a-z0-9][a-z0-9_.-]{0,79}\z/
    MAX_FACTS = 500
    MAX_VALUE = 2_000

    attr_reader :applicant, :facts

    def self.load(path, audience: nil)
      text = File.read(path, encoding: "UTF-8")
      data = File.extname(path).casecmp?(".json") ? JSON.parse(text) : YAML.safe_load(text, permitted_classes: [ Date, Time ])
      new(data, audience: audience)
    rescue Psych::Exception, JSON::ParserError => e
      raise Error, "the facts pack does not parse: #{e.message}"
    end

    # audience: when given, only facts that name this audience are kept.
    def initialize(data, audience: nil)
      raise Error, "a facts pack is a mapping with applicant and facts" unless data.is_a?(Hash)

      @applicant = data["applicant"].to_s.strip
      raise Error, "the facts pack names no applicant (form-fill.md §2: pin the applicant first)" if @applicant.empty?

      default = Array(data["audience"]).map(&:to_s)
      rows = data["facts"]
      raise Error, "the facts pack holds no facts list" unless rows.is_a?(Array)
      raise Error, "a facts pack holds at most #{MAX_FACTS} facts" if rows.size > MAX_FACTS

      @facts = rows.map { |row| fact(row, default) }
      keys = @facts.map(&:key)
      raise Error, "the facts pack repeats a key: #{keys.detect { |k| keys.count(k) > 1 }}" if keys.uniq.size != keys.size

      @facts.select! { |f| f.audience.include?(audience.to_s) } if audience
    end

    def [](key) = facts.find { |f| f.key == key }
    def key?(key) = !self[key].nil?
    def to_a = facts.map(&:to_h)

    private

    def fact(row, default)
      raise Error, "each fact is a mapping with key and value" unless row.is_a?(Hash)

      key = row["key"].to_s
      raise Error, "a fact key is lower-case letters, digits, _ . -: #{key.inspect}" unless KEY.match?(key)

      value = row["value"]
      value = value.to_s unless value.is_a?(String)
      raise Error, "fact #{key} has no value" if value.strip.empty?
      raise Error, "fact #{key} is longer than #{MAX_VALUE} characters" if value.length > MAX_VALUE

      audience = row.key?("audience") ? Array(row["audience"]).map(&:to_s) : default
      Fact.new(key: key, value: value, as_of: row["as_of"]&.to_s, source: row["source"]&.to_s, audience: audience, note: row["note"]&.to_s)
    end
  end
end
