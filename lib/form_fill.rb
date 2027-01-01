# frozen_string_literal: true

# The form-fill engine (lib/form_fill/README.md): a form
# file goes in, a filled COPY comes out, and the model never touches the file.
#
#   FormFill::Extract  a form file      -> its answer fields (code only)
#   FormFill::Plan     fields + facts   -> ONE no-tools model run -> checked JSON
#   FormFill::Fill     file + plan      -> a filled copy; the original is not opened for writing
#   FormFill::Filer    the copy         -> a named Drive folder, returns the link
#
# A form from outside the company is untrusted content. So the parsers here read
# bytes and never execute anything from the file (no macros, no formulas, no
# external links), and the one model run gets no tools: it can only propose
# values, which FormFill::Plan::Validator checks before code writes any of them.
#
# The files under lib/form_fill/ depend only on the standard library, nokogiri
# and rubyzip, so bin/form-fill runs extract, plan and fill without booting
# Rails; only `file` (Drive) loads the app.
module FormFill
  class Error < StandardError; end
  # A file, format or cell the engine does not handle. Nothing was written.
  class Unsupported < Error; end
  # Drive refused the upload before it wrote anything: no copy exists, so the
  # same plan may be filed again.
  class NotFiled < Error; end
  # The model's plan broke a rule. Nothing was written.
  class Refused < Error; end

  # The largest form the engine reads. A vendor form is well under 1 MB.
  MAX_BYTES = 25 * 1024 * 1024

  def self.read_file(path)
    size = File.size(path)
    raise Unsupported, "#{File.basename(path)} is #{size} bytes; the engine reads forms up to #{MAX_BYTES}" if size > MAX_BYTES

    File.binread(path)
  end
end
