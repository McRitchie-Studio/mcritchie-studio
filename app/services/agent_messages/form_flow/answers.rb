module AgentMessages
  class FormFlow
    # Reads a person's reply to the numbered questions, in code. No model reads
    # it here: the text is split by the numbers the person typed, stored with
    # the person as its source, and handed to the next plan run as facts.
    #
    #   "1. Pat Example, 555-0100\n2) Net 30"   two answers, to questions 1 and 2
    #   "Net 30" with ONE question open         that question's answer
    #   anything else                           one general answer (n nil): the
    #                                           plan run may use it for any open
    #                                           question, and none counts as answered
    module Answers
      NUMBERED = /\A\s*(?:#|Q\s*)?(\d{1,2})\s*[.):\-]\s*(.*)\z/i
      MAX_TEXT = 1_500

      module_function

      # [[n or nil, text]] in the order written. `open` is the numbers asked.
      # Words before the first number ("Here you go:") are dropped; a line with
      # no number carries on the answer above it.
      def parse(text, open)
        whole = text.to_s.strip
        return [] if whole.empty?

        found = []
        whole.each_line do |line|
          match = NUMBERED.match(line.chomp)
          if match && open.include?(match[1].to_i)
            found << [ match[1].to_i, match[2].strip ]
          elsif found.any?
            found.last[1] = "#{found.last[1]}\n#{line.strip}".strip
          end
        end
        found.reject! { |_, answer| answer.empty? }
        return found.map { |n, answer| [ n, answer[0, MAX_TEXT] ] } if found.any?

        [ [ (open.first if open.one?), whole[0, MAX_TEXT] ] ]
      end

      # The entries to store for `message`, numbered on from the thread's last.
      def entries(thread, message, person)
        asked = thread.asked
        seq = thread.answers.map { |answer| answer["seq"].to_i }.max.to_i
        parse(message.content, asked.map { |q| q["n"] }).map do |n, text|
          question = asked.find { |q| q["n"] == n }
          { "seq" => (seq += 1), "n" => n, "question" => question&.fetch("question", nil), "addresses" => Array(question&.fetch("addresses", nil)),
            "text" => text, "source" => source(person, message), "person_id" => person.id, "message_id" => message.id,
            "at" => Time.current.iso8601 }
        end
      end

      def source(person, message)
        name = FormFill::Classify.clip(message.author_name.presence || person.display_name.presence || "the sender", 80)
        "#{name}, in the Teams chat"
      end

      # The questions of `listed` (a checked plan's) that are still OPEN: not
      # one the person already answered by number. A question is the same one
      # when every field it would fill was covered by an answered question, or,
      # with no fields named, when its words are. Renumbered from 1.
      def still_open(listed, answers)
        numbered = answers.select { |answer| answer["n"] }
        covered = numbered.flat_map { |answer| Array(answer["addresses"]) }.to_set
        said = numbered.map { |answer| words(answer["question"]) }.to_set
        open = Array(listed).reject do |question|
          addresses = Array(question["addresses"])
          addresses.any? ? addresses.all? { |address| covered.include?(address) } : said.include?(words(question["question"]))
        end
        open.each_with_index.map { |question, index| question.merge("n" => index + 1) }
      end

      def words(text) = text.to_s.downcase.scan(/[a-z0-9]+/).join(" ")
    end
  end
end
