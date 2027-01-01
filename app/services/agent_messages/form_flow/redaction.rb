module AgentMessages
  class FormFlow
    # Keeps a sensitive fact's value out of the words a reply shows. A question
    # can quote one: the model wrote it, or code asks to confirm a value the
    # model reshaped ("98-7654321 (EIN)"). Such a question is replaced, before
    # the plan is stored, by one that names the field and not the value. The
    # same holds for the reason the model gives for an owner-only field.
    class Redaction
      # Shorter runs are ordinary words and numbers ("LLC", "30").
      MIN = 4

      def initialize(values)
        @values = values.map { |value| squash(value) }.select { |value| value.length >= MIN }
        @digits = values.map { |value| value.to_s.gsub(/\D/, "") }.select { |value| value.length >= MIN }
      end

      def call(plan, fields)
        labels = Array(fields).to_h { |field| [ field["address"], field["label"] ] }
        plan.merge(
          "questions" => plan["questions"].map { |q| shows?(q["question"]) ? q.merge("question" => instead(q, labels)) : q },
          "owner_only" => plan["owner_only"].map { |o| shows?(o["reason"]) ? o.merge("reason" => "the owner answers this") : o }
        )
      end

      # Whether `text` carries a value, however it is spaced or punctuated, or
      # a run of its digits long enough to matter.
      def shows?(text)
        flat = squash(text)
        return true if @values.any? { |value| flat.include?(value) }

        digits = text.to_s.gsub(/\D/, "")
        @digits.any? { |value| digits.include?(value) || text.to_s.scan(/\d{#{MIN},}/).any? { |run| value.include?(run) } }
      end

      private

      def squash(text) = text.to_s.downcase.gsub(/[^[:alnum:]]/, "")

      def instead(question, labels)
        named = Array(question["addresses"]).filter_map { |address| labels[address].presence }.uniq.first(3)
        named = named.empty? ? "one of the blanks" : named.map { |label| "\"#{label}\"" }.join(", ")
        "Please type what belongs in #{named}. The records hold a value I do not show here."
      end
    end
  end
end
