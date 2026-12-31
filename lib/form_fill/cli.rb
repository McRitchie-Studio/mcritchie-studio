# frozen_string_literal: true

require "json"
require "optparse"

module FormFill
  # bin/form-fill's verbs. Each one is a thin shell over a service a caller can
  # drive itself, turn by turn: Extract.call, Plan.call, Fill.call, Filer.call.
  module Cli
    USAGE = <<~TEXT
      usage: bin/form-fill extract FILE [--out FIELDS.json]
             bin/form-fill plan FIELDS.json --facts PACK [--audience NAME] [--out PLAN.json]
             bin/form-fill fill FILE PLAN.json --out COPY
             bin/form-fill file COPY --drive-folder ID --subject ADDRESS [--name NAME]
             bin/form-fill [VERB] --help

      extract  list the form's answer fields (.xls, .xlsx, .docx). Code only.
      plan     ONE no-tools model run maps the fields to the facts pack; code checks its JSON.
               With no --audience the pack is read as office_admin.
      fill     write the plan's values into COPY. FILE is never changed.
      file     upload COPY to the Drive folder as ADDRESS, and print the link.

      A plan and a filled copy hold real company facts: keep them out of this
      repository, the task board and a PR.
      Exit: 0 ok · 1 the step failed or was refused · 2 usage.
    TEXT

    module_function

    # The whole line is parsed before any verb runs. An unknown flag raises
    # OptionParser::ParseError, which bin/form-fill turns into exit 2.
    def run(argv, out: $stdout, err: $stderr, plan_runner: nil, drive_client: nil)
      argv = argv.dup
      verb = argv.shift
      opts = parse(argv)
      return usage(out, 0) if opts[:help] || %w[-h --help help].include?(verb)
      return usage(err, 2) unless %w[extract plan fill file].include?(verb)

      result = send(verb, argv, opts, plan_runner: plan_runner, drive_client: drive_client)
      return usage(err, 2) if result.nil?

      emit(result, opts[:out_json], out)
      0
    rescue Error, Errno::ENOENT, Errno::EACCES, JSON::ParserError => e
      err.puts "bin/form-fill #{verb}: #{e.message}"
      1
    end

    def usage(io, code)
      io.puts USAGE
      code
    end

    def parse(argv)
      opts = {}
      OptionParser.new do |o|
        o.on("--out PATH") { |v| opts[:out] = v }
        o.on("--facts PACK") { |v| opts[:facts] = v }
        o.on("--audience NAME") { |v| opts[:audience] = v }
        o.on("--drive-folder ID") { |v| opts[:folder] = v }
        o.on("--subject ADDRESS") { |v| opts[:subject] = v }
        o.on("--name NAME") { |v| opts[:name] = v }
        o.on("-h", "--help") { opts[:help] = true }
      end.parse!(argv)
      opts
    end

    def emit(result, path, out)
      json = JSON.pretty_generate(result)
      return out.puts(json) if path.nil?

      File.write(path, "#{json}\n")
      out.puts "wrote #{path}"
    end

    # --out never names a file the step reads: `extract FORM --out FORM` would
    # replace the form with its own field list. A link to the same file counts.
    def guard_out!(out, inputs)
      return if out.nil?

      target = File.expand_path(out)
      inputs.compact.each do |input|
        same = target == File.expand_path(input) || (File.exist?(target) && File.exist?(input) && File.identical?(target, input))
        raise Error, "--out must not be #{File.basename(input)}: the step reads that file and would overwrite it" if same
      end
    end

    def extract(argv, opts, **)
      return nil unless argv.size == 1

      guard_out!(opts[:out], argv)
      opts[:out_json] = opts[:out]
      Extract.call(argv.first)
    end

    def plan(argv, opts, plan_runner:, **)
      return nil unless argv.size == 1 && opts[:facts]

      guard_out!(opts[:out], [ argv.first, opts[:facts] ])
      opts[:out_json] = opts[:out]
      extraction = JSON.parse(File.read(argv.first))
      raise Error, "#{argv.first} is not the output of bin/form-fill extract" unless extraction.is_a?(Hash) && extraction["fields"].is_a?(Array)

      Plan.call(extraction: extraction, facts: FactsPack.load(opts[:facts], audience: opts[:audience]), runner: plan_runner)
    end

    def fill(argv, opts, **)
      return nil unless argv.size == 2 && opts[:out]

      guard_out!(opts[:out], [ argv[1] ])
      Fill.call(source: argv[0], plan: JSON.parse(File.read(argv[1])), out: opts[:out])
    end

    def file(argv, opts, drive_client:, **)
      return nil unless argv.size == 1 && opts[:folder] && opts[:subject]

      Filer.call(path: argv.first, folder_id: opts[:folder], subject: opts[:subject], name: opts[:name], client: drive_client)
    end
  end
end
