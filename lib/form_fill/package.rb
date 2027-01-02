# frozen_string_literal: true

require "zip"
require "nokogiri"
require "stringio"

module FormFill
  # An Office Open XML file (.xlsx, .docx): a zip of XML parts. Reads parts with
  # size caps (a form from outside is untrusted, and a zip can lie about how
  # big it is), and writes a copy in which only the named parts change.
  #
  # XML is parsed with the network off and entities not expanded, so a part
  # cannot pull in a local file or a remote one.
  class Package
    MAGIC = "PK\x03\x04".b.freeze
    MAX_ENTRIES = 2_000
    MAX_PART = 25 * 1024 * 1024
    MAX_TOTAL = 60 * 1024 * 1024

    def self.zip?(bytes) = bytes.byteslice(0, 4) == MAGIC

    def initialize(bytes)
      @bytes = bytes
      @parts = {}
      total = 0
      Zip::File.open_buffer(StringIO.new(bytes.dup)) do |zip|
        raise Unsupported, "the file holds too many parts" if zip.size > MAX_ENTRIES

        zip.each do |entry|
          next unless entry.file?
          raise Unsupported, "part #{entry.name} is too large" if entry.size > MAX_PART

          data = entry.get_input_stream.read(MAX_PART + 1).to_s
          total += data.bytesize
          raise Unsupported, "the file unpacks too large" if data.bytesize > MAX_PART || total > MAX_TOTAL

          @parts[entry.name] = data
        end
      end
    rescue Zip::Error => e
      raise Unsupported, "not a readable Office file: #{e.message}"
    end

    def part?(name) = @parts.key?(name)
    def names = @parts.keys

    def xml(name)
      data = @parts[name] or raise Unsupported, "the file has no #{name}"
      # Counted before the parse: a tree costs far more than its text, so 27 KB
      # of zipped empty paragraphs grew the process by gigabytes.
      if data.bytesize > Limits::MAX_XML || data.count("<") > Limits::MAX_XML_TAGS || data.count("=") > Limits::MAX_XML_ATTRIBUTES
        raise Unsupported, "#{name} holds far more than a form does; the engine does not read it"
      end

      Nokogiri::XML(data) { |config| config.nonet }.tap do |doc|
        raise Unsupported, "#{name} is empty or damaged" if doc.root.nil?
      end
    end

    # The bytes of a copy in which each part of `changed` (name => XML document)
    # replaces the original. Every other part is carried over as it was read.
    def write(changed)
      buffer = Zip::OutputStream.write_buffer(StringIO.new(+"".b)) do |out|
        @parts.each do |name, data|
          out.put_next_entry(name)
          out.write(changed.key?(name) ? changed[name].to_xml(save_with: Nokogiri::XML::Node::SaveOptions::AS_XML) : data)
        end
      end
      buffer.string
    end
  end
end
