# frozen_string_literal: true

module FormFill
  # Step 1: a form file -> its answer fields. Code only; no model, and nothing
  # in the file is executed.
  #
  # Each field: address (where the answer is written), label (the words that
  # ask for it), kind (text, checkbox, choice, date, signature), context (the
  # words around it), options (for a checkbox or a choice: label and address of
  # each), and owner_only (set when only the owner may answer; see Classify).
  #
  # `text` is every line of words on the form with its address, so the planner
  # can read the layout the labels alone do not carry.
  module Extract
    module_function

    # One deadline covers the whole read (FormFill::Limits): open, fields, text.
    def call(path)
      Limits.guard { from(Document.open(path), name: File.basename(path)) }
    end

    # The same, from bytes already in memory (a chat upload).
    def bytes(bytes, name: nil)
      raise Unsupported, "#{name || 'the file'} is #{bytes.bytesize} bytes; the engine reads forms up to #{MAX_BYTES}" if bytes.bytesize > MAX_BYTES

      Limits.guard { from(Document.new(bytes), name: name) }
    end

    def from(document, name: nil)
      Limits.guard do
        { "file" => name, "format" => document.format.to_s, "sha256" => document.sha256,
          "fields" => document.fields, "text" => document.text_map }
      end
    end
  end
end
