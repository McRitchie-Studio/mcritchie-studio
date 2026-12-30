# frozen_string_literal: true

require "fileutils"
require "tempfile"

module FormFill
  # Step 3: a form + a checked plan -> a filled COPY.
  #
  # The original is read once and never opened for writing. The copy is built
  # from those bytes (form-fill.md §5: rebuild from the original every time),
  # the plan is checked again against the fields of THIS file, and the copy is
  # read back: every value must show where it was written, or the fill fails
  # and no copy is left behind.
  module Fill
    module_function

    def call(source:, plan:, out:)
      source = File.expand_path(source)
      out = File.expand_path(out)
      guard_paths(source, out)

      document = Document.open(source)
      before = document.sha256
      if plan["form_sha256"] && plan["form_sha256"] != before
        raise Refused, "this plan was made for another file (its fingerprint does not match #{File.basename(source)})"
      end

      writes = Plan::Validator.new(fields: document.fields).writes!(plan)
      bytes = document.write(writes)
      copy = Document.new(bytes)
      missing = writes.reject { |address, value| copy.shows?(address, value) }.keys
      raise Error, "the copy does not show #{missing.size} value(s): #{missing.first(5).join(', ')}" if missing.any?
      raise Error, "#{File.basename(source)} changed while it was read; nothing was written" if Digest::SHA256.file(source).hexdigest != before

      write_copy(out, bytes)
      { "out" => out, "written" => writes.size, "verified" => true, "source_sha256" => before,
        "copy_sha256" => Digest::SHA256.hexdigest(bytes) }
    end

    def guard_paths(source, out)
      raise Error, "no such form: #{source}" unless File.file?(source)
      raise Error, "--out must not be the original" if out == source || (File.exist?(out) && File.identical?(source, out))
      raise Error, "--out must keep the original's extension (#{File.extname(source)})" unless File.extname(out).casecmp?(File.extname(source))
      raise Error, "no such folder: #{File.dirname(out)}" unless File.directory?(File.dirname(out))
    end

    # Whole or not at all: written beside the target, then renamed over it.
    def write_copy(out, bytes)
      temp = Tempfile.create([ ".form-fill-", File.extname(out) ], File.dirname(out), binmode: true)
      temp.write(bytes)
      temp.close
      File.rename(temp.path, out)
    rescue StandardError
      FileUtils.rm_f(temp.path) if temp
      raise
    end
  end
end
