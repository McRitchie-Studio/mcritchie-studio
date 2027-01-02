# frozen_string_literal: true

module FormFill
  # What kind of answer a field wants, and whether only the owner may give it,
  # read from the words printed beside it. docs/agents/modules/form-fill.md §5,
  # "Never fill": signatures, initials, dates beside a signature, attestations.
  # The engine adds ownership statements (the epic's ruling of 2026-12-30) and
  # agreement boxes ("I agree", "I accept the terms"): ticking one binds the
  # company, so it is the owner's to tick.
  #
  # These patterns are the CODE's floor. The model may list more fields as
  # owner-only; it can never list fewer (FormFill::Plan::Validator).
  module Classify
    # A lone "X" before a line is where a person signs.
    SIGNED = /\bsignatures?\b|\bsigned\b|\bsign here\b|\binitials?\b|\bautograph\b|\bsignator(?:y|ies)\b|\A\s*(?:x|by|sign(?:\s+name)?)\s*:?\s*\z|\b(?:accepted|approved|authorized|agreed)(?:\s+(?:and|&)\s+\w+)?(?:\s+by)?\s*:?\s*\z/i
    # The same and the requests to sign. SIGNED alone says whether a field above
    # a heading is a signature already.
    SIGNATURE = Regexp.union(SIGNED, /\bsign below\b|\bplease sign\b/i)
    DATE = /\bdated?\b/i
    # "Certification" alone heads a sworn block; "ISO certification number" asks for a record.
    SWORN = Regexp.union(
      /\bcertify\b|\bcertifies\b|\bhereby\b|\battest|\bsworn\b|\bswear\b|\bperjury\b|\baffirm|\bdeclare/i,
      /\A\s*certifications?\s*:?\s*\z|\bcertification\s+(?:of|statement|by)\b/i, /\bundersigned\b/i, /\bnotar(?:y|ized)\b/i, /\bpenalty of law\b/i
    )
    AGREEMENT = Regexp.union(
      /\b(?:I|we|vendor|supplier|seller|applicant|company|contractor|subcontractor)\s+(?:\(we\)\s+)?(?:hereby\s+)?(?:(?:agree|accept|acknowledge|consent|understand|authorize|confirm|represent|warrant)s?|have\s+read)\b/i,
      /\bagrees?\s+(?:to|that|with)\b/i, /\bterms\s+and\s+conditions\b/i, /\backnowledge?ments?\b/i
    )
    OWNERSHIP = Regexp.union(
      /\b(?:woman|women|minority|veteran|indigenous|disabled|family)[- ]owned\b/i, /\bowned by\b/i, /\bownership\b/i,
      /\b[WMD]BE\b/, /business enterprise/i, /\brelated to an?\b/i, /\bbusiness interest\b/i, /\bconflict of interest\b/i,
      /(?:%|\bpercent(?:age)?\b)\s*(?:of\s+)?own/i, /\b(?:principal|beneficial)\s+owners?\b/i, /\bdisadvantaged\b/i
    )

    MAX_CAPTION = 120
    # A paper someone signed, named in an instruction; it asks for no signature here.
    SIGNED_PAPER = /\bsigned\s+(?:and\s+dated\s+)?(?:forms?|cop(?:y|ies)|documents?|originals?|agreements?|contracts?|applications?|pages?|orders?|quotes?|proposals?|w-?9)\b/i

    REASONS = {
      signature: "signature or initials",
      signature_date: "date beside a signature",
      sworn: "sworn or certified statement",
      agreement: "agreement or acknowledgement",
      ownership: "ownership statement"
    }.freeze

    module_function

    # "signature", "date" or nil (the caller's own default: text, checkbox, choice).
    def kind(label)
      return "signature" if SIGNATURE.match?(label.to_s)

      "date" if DATE.match?(label.to_s)
    end

    # The owner-only reason the words give, or nil. `text` is the label plus the
    # question it continues.
    def owner_only(text)
      return REASONS[:signature] if SIGNATURE.match?(text.to_s)
      return REASONS[:sworn] if SWORN.match?(text.to_s)
      return REASONS[:agreement] if AGREEMENT.match?(text.to_s)

      REASONS[:ownership] if OWNERSHIP.match?(text.to_s)
    end

    # Whether a line beside a blank (under it, under its label, or heading it)
    # names it a signature. "Signature of Authorized Representative." does; an
    # instruction about a signed paper ("Return the signed form") does not.
    def signature_caption?(text)
      line = text.to_s.strip
      line.length <= MAX_CAPTION && SIGNATURE.match?(line.gsub(SIGNED_PAPER, ""))
    end

    # Who may answer, from EVERY word printed about a field, unclipped: a label
    # is shortened to be shown, and the words past the cut still bind. `said`
    # is what asks for the answer. `caption` is the line just under the blank,
    # read for a signature only ("By: ____" over "Authorized Signature"); a
    # longer line there is the next paragraph, not a caption.
    # Returns [signature?, reason or nil].
    def verdict(said, caption: nil)
      said = said.map(&:to_s)
      signed = said.any? { |text| SIGNATURE.match?(text) } || Array(caption).any? { |text| signature_caption?(text) }
      [ signed, signed ? REASONS[:signature] : said.filter_map { |text| owner_only(text) }.first ]
    end

    # A bare "Date" closes a By / Name / Title / Date block; a named date must sit closer.
    def date_reach(field) = field["label"].to_s.match?(/\A\s*date\s*:?\s*\z/i) ? 4 : 2

    # Marks every date field that sits beside a signature. `near` answers
    # whether two fields are neighbours; each format has its own geometry.
    def mark_signature_dates(fields)
      signatures = fields.select { |f| f["kind"] == "signature" }
      fields.each do |field|
        next unless field["kind"] == "date" && field["owner_only"].nil?

        Limits.tick!
        field["owner_only"] = REASONS[:signature_date] if signatures.any? { |s| yield(field, s) }
      end
    end

    def clip(text, max = 200)
      clean = text.to_s.gsub(/[[:cntrl:]]+/, " ").gsub(/\s+/, " ").strip
      clean.length > max ? "#{clean[0, max]}…" : clean
    end
  end
end
