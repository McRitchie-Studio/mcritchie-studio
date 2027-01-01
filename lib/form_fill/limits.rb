# frozen_string_literal: true

module FormFill
  # The bounds on reading one form. A form from outside the company is
  # untrusted, and a small file can be shaped to cost minutes and gigabytes:
  # many directory entries naming one sector chain, a long run of empty
  # records, one merged range over a whole sheet. So the readers count what
  # they take (the constants below), and every loop over the file's own data
  # calls #tick!, which refuses once the deadline has passed. A refusal is
  # FormFill::Unsupported: nothing was written, and the caller says so.
  module Limits
    # Seconds one read of one form may take: open, fields and text together.
    DEADLINE = 15
    # Directory entries in a Compound File. A workbook holds under fifty.
    MAX_STREAMS = 1_024
    # Records in a Workbook stream. A vendor form holds a few thousand.
    MAX_RECORDS = 250_000
    # Cells with text or a format, per sheet.
    MAX_CELLS = 250_000
    # Merged ranges per sheet, the cells one may cover, and all of them together.
    MAX_MERGES = 10_000
    MAX_MERGE_AREA = 50_000
    MAX_MERGED_CELLS = 200_000
    # One XML part of an Office file, before it is parsed: its bytes, its tags
    # (opening and closing) and its attributes.
    MAX_XML = 12 * 1024 * 1024
    MAX_XML_TAGS = 400_000
    MAX_XML_ATTRIBUTES = 600_000
    # Places to write, per sheet or per Word document.
    MAX_SLOTS = 5_000

    KEY = :form_fill_deadline

    module_function

    # Runs the block under one deadline. Nested calls keep the outer one, so a
    # whole extract (open, fields, text) shares a single budget.
    def guard(seconds = DEADLINE)
      return yield if Thread.current[KEY]

      Thread.current[KEY] = now + seconds
      begin
        yield
      ensure
        Thread.current[KEY] = nil
      end
    end

    def tick!
      deadline = Thread.current[KEY]
      raise Unsupported, "the file took too long to read; it is not a form the engine fills" if deadline && now > deadline
    end

    def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  end
end
