module AgentMessages
  class FormFlow
    # The facts pack for one form, built from the company's RECORDS: the hub's
    # Fact rows for the configured subject (docs/agents/modules/knowledge-capture.md,
    # "Facts are records on the hub"), at the sensitivity levels the configured
    # audience may see, plus what the person has answered in this chat.
    #
    # An answer is one more fact in the pack, with the person as its source
    # (lib/form_fill/README.md). It lives on the FormThread only: nothing here
    # writes a Fact, so an answer typed in a chat never becomes a company record
    # without the knowledge-capture SOP.
    #
    # A pointer fact (no value) and a retired or superseded one are left out.
    # The newest current fact wins a key. The rows in business-data/FACTS.md
    # that were never imported into fact records are not read here.
    class Records
      # Fact rows read for one pack; FormFill::FactsPack holds 500 with the answers.
      MAX_FACTS = 440
      ANSWER_KEY = "answer_%d".freeze

      def initialize(forms, answers = [])
        @forms = forms
        @answers = Array(answers)
      end

      def pack
        raise NotReady, "the fact records cannot be read (the encryption key is not set)" unless Fact.encryption_ready?

        rows = fact_rows
        applicant = rows.find { |row| row["key"] == @forms.applicant_key }&.fetch("value")
        raise NotReady, "the records hold no #{@forms.applicant_key} fact, so nobody is named as the applicant" if applicant.blank?

        FormFill::FactsPack.new({ "applicant" => applicant, "audience" => [ @forms.audience ], "facts" => rows + answer_rows },
                                audience: @forms.audience)
      end

      # The keys whose value is a sensitive fact: a reply names the field, not the value.
      def sensitive_keys = facts.select(&:sensitive?).map(&:key).to_set

      private

      def facts
        @facts ||= begin
          type, slug = @forms.facts_subject || raise(NotReady, "no facts subject is set (#{@forms.facts_subject_env})")
          Fact.for_subject(type, slug).current.where(sensitivity: @forms.sensitivities).newest_first.limit(MAX_FACTS * 2)
              .reject(&:pointer?).uniq(&:key).first(MAX_FACTS)
              .select { |fact| FormFill::FactsPack::KEY.match?(fact.key) && fact.value.length <= FormFill::FactsPack::MAX_VALUE }
        end
      end

      def fact_rows
        facts.map do |fact|
          { "key" => fact.key, "value" => fact.value, "as_of" => fact.recorded_at.to_date.iso8601,
            "source" => "#{fact.source_kind}:#{fact.source_ref}", "note" => fact.source_note }.compact
        end
      end

      def answer_rows
        @answers.filter_map do |answer|
          text = answer["text"].to_s.strip
          next if text.empty?

          note = if answer["question"].present?
                   "The office's answer to the question: #{answer['question']}"
                 else
                   "A reply from the office; it may answer any open question"
                 end
          { "key" => format(ANSWER_KEY, answer["seq"].to_i), "value" => text[0, FormFill::FactsPack::MAX_VALUE],
            "as_of" => answer["at"].to_s[0, 10].presence, "source" => answer["source"].to_s, "note" => note }.compact
        end
      end
    end
  end
end
