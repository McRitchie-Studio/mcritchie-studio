module AgentMessages
  class FormFlow
    # The words the bot posts for a form, written by CODE from the checked plan.
    # No model text is posted as it came: a label and a question began in a file
    # from outside the company, and Teams renders Markdown, so #plain strips what
    # could draw a link or a mention before either is shown.
    module Reply
      MAX_LINES = 40
      OWNER = "Alex McRitchie".freeze

      module_function

      # A draft with questions open. `fills` is what to list as filled now.
      def draft(thread, plan, fills, open, sensitive, first:)
        total = thread.extraction["fields"].to_a.size
        lead = if first
                 "**#{plain(thread.filename)}**: I filled #{plan['fills'].size} of #{total} blanks from the company records."
               else
                 "**#{plain(thread.filename)}**: #{plan['fills'].size} of #{total} blanks are filled now."
               end
        [ lead, filled(fills, sensitive, first ? "Filled" : "Filled from your answers"),
          questions(open), owner_only(plan),
          "Reply with your answers and I will finish the form. Say \"file it\" to file it as it is, or \"cancel\" to stop." ]
          .compact.join("\n\n")
      end

      def filed(thread, plan, fills, open, sensitive, link, capped: false)
        lines = [ "**#{plain(thread.filename)}** is filled and filed: #{link}",
                  "#{plan['fills'].size} of #{thread.extraction['fields'].to_a.size} blanks are filled. The form you sent is unchanged; this is a copy." ]
        lines << "I asked #{MAX_TURNS} times, so I filed it with what I have." if capped
        lines << filled(fills, sensitive, "Filled")
        lines << left_blank(thread, plan, open)
        lines << owner_only(plan)
        lines.compact.join("\n\n")
      end

      def filled(fills, sensitive, heading)
        return nil if fills.empty?

        lines = fills.map do |fill|
          # A fact's key is its name ("tax-id"), never its value (FactsPack::KEY).
          hidden = Array(fill["source"]).map(&:to_s) & sensitive.to_a
          "- #{label(fill['label'])}: #{hidden.any? ? "filled from #{hidden.join(', ')} (not shown here)" : value(fill['value'])}"
        end
        list("**#{heading}**", lines)
      end

      def questions(open)
        return nil if open.empty?

        lines = open.map { |question| "#{question['n']}. #{plain(question['question'], 300)}" }
        list("**Questions** (answer by number, for example \"1. ...\")", lines)
      end

      def owner_only(plan)
        items = Array(plan["owner_only"])
        return nil if items.empty?

        lines = items.map { |item| "- #{label(item['label']).presence || item['address']} (#{plain(item['reason'], 80)})" }
        list("**For #{OWNER}** (left blank; only he can answer)", lines)
      end

      def left_blank(thread, plan, open)
        labels = thread.extraction["fields"].to_a.to_h { |field| [ field["address"], field["label"] ] }
        addresses = (Array(plan["blank"]) + open.flat_map { |question| Array(question["addresses"]) }).uniq
        return nil if addresses.empty?

        list("**Left blank** (no answer on record)", addresses.map { |address| "- #{label(labels[address]).presence || address}" })
      end

      def list(heading, lines)
        shown = lines.first(MAX_LINES)
        shown << "- and #{lines.size - MAX_LINES} more" if lines.size > MAX_LINES
        ([ heading ] + shown).join("\n")
      end

      # Text that began in the form or in the model's reply, made safe to post:
      # one line, clipped, no link, and none of the marks Teams reads as
      # Markdown, a mention or HTML.
      def plain(text, max = 160)
        FormFill::Classify.clip(text.to_s, max)
                          .gsub(%r{(?:https?://|www\.)[^\s)\]>]+}i, "(link removed)")
                          .gsub(/[\[\]<>`*_~|\\#]/, " ").gsub(/\s+/, " ").strip
      end

      # A field's label, without the colon the form printed after it.
      def label(text) = plain(text).sub(/[\s:]+\z/, "")

      # A value code wrote from a fact or from the person's own answer.
      def value(text) = FormFill::Classify.clip(text.to_s, 160).gsub(/[\[\]<>`]/, " ").gsub(/\s+/, " ").strip
    end
  end
end
