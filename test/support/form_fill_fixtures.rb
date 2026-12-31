require "zip"
require "caxlsx"

# Synthetic forms for the form-fill tests. Every word is invented: this
# repository is public, so no real form and no real company fact belongs here.
module FormFillFixtures
  XLS = Rails.root.join("test/fixtures/files/form_fill/supplier_form.xls")

  W = "http://schemas.openxmlformats.org/wordprocessingml/2006/main".freeze
  W14 = "http://schemas.microsoft.com/office/word/2010/wordml".freeze

  def xls_bytes = XLS.binread

  # Sheet "Form" is drawn with lines and boxes; sheet "Plain" with none.
  def xlsx_bytes
    package = Axlsx::Package.new
    book = package.workbook
    line = book.styles.add_style(border: { style: :thin, color: "000000", edges: [ :bottom ] })
    box = book.styles.add_style(border: { style: :thin, color: "000000" })
    book.add_worksheet(name: "Form") do |sheet|
      sheet.add_row [ "Supplier legal name:", nil, nil, nil, nil ], style: [ nil, nil, line, line, line ]
      sheet.add_row [ "Do you require a 1099?", nil, nil, "Yes", nil, "No" ], style: [ nil, nil, box, nil, box, nil ]
      sheet.add_row []
      sheet.add_row [ "Email:", nil, nil, nil, nil ], style: [ nil, nil, line, line, line ]
      sheet.add_row [ "Total:", "=1+1" ], escape_formulas: false
      sheet.add_row []
      sheet.add_row [ "Certified by (signature):", nil ], style: [ nil, line ]
      %w[A1:B1 C1:E1 A4:B4 C4:E4].each { |range| sheet.merge_cells(range) }
    end
    book.add_worksheet(name: "Plain") { |sheet| sheet.add_row [ "Name:" ] }
    package.to_stream.read
  end

  def docx_bytes(body = DOCX_BODY)
    document = %(<?xml version="1.0" encoding="UTF-8" standalone="yes"?>) +
               %(<w:document xmlns:w="#{W}" xmlns:w14="#{W14}"><w:body>#{body}</w:body></w:document>)
    buffer = Zip::OutputStream.write_buffer(StringIO.new(+"".b)) do |out|
      { "[Content_Types].xml" => "<Types/>", "word/styles.xml" => "<styles kept=\"yes\"/>", "word/document.xml" => document }.each do |name, data|
        out.put_next_entry(name)
        out.write(data)
      end
    end
    buffer.string
  end

  def self.para(text) = "<w:p><w:r><w:t xml:space=\"preserve\">#{text}</w:t></w:r></w:p>"
  def self.words(text) = "<w:r><w:t xml:space=\"preserve\">#{text}</w:t></w:r>"

  PLACEHOLDER = "<w:sdtContent><w:r><w:rPr><w:rStyle w:val=\"PlaceholderText\"/></w:rPr><w:t>Click here.</w:t></w:r></w:sdtContent>".freeze
  CHECKBOX = "<w:sdt><w:sdtPr><w14:checkbox><w14:checked w14:val=\"0\"/><w14:checkedState w14:val=\"2612\"/>" \
             "</w14:checkbox></w:sdtPr><w:sdtContent><w:r><w:t>\u2610</w:t></w:r></w:sdtContent></w:sdt>".freeze

  DOCX_BODY = [
    "<w:p>#{words('Supplier name: ')}#{words('____')}#{words('______ Phone: __________')}</w:p>",
    "<w:p>#{words('Entity type: ')}<w:sdt><w:sdtPr><w:alias w:val=\"Entity type\"/><w:dropDownList>" \
    "<w:listItem w:displayText=\"Corporation\" w:value=\"c\"/><w:listItem w:displayText=\"LLC\" w:value=\"l\"/>" \
    "</w:dropDownList><w:showingPlcHdr/></w:sdtPr>#{PLACEHOLDER}</w:sdt></w:p>",
    "<w:p>#{words('Tax ID: ')}<w:sdt><w:sdtPr><w:text/><w:showingPlcHdr/></w:sdtPr>#{PLACEHOLDER}</w:sdt></w:p>",
    "<w:p>#{words('Do you require a 1099? ')}#{CHECKBOX}#{words(' Yes ')}#{CHECKBOX}#{words(' No')}</w:p>",
    "<w:tbl><w:tr><w:tc>#{para('Remit-to street')}</w:tc><w:tc><w:p/></w:tc></w:tr>" \
    "<w:tr><w:tc>#{para('City')}</w:tc><w:tc><w:p/></w:tc></w:tr></w:tbl>",
    para("I hereby certify the above is true."),
    para("______________"),
    para("Authorized Signature"),
    para("Date: ________")
  ].join.freeze

  # A plan as Plan::Validator would hand it on, from address => value pairs.
  def plan_of(fills, sha: nil)
    { "form_sha256" => sha, "fills" => fills.map { |address, value| { "address" => address, "value" => value, "source" => "test" } } }.compact
  end

  def facts_pack(facts = { "legal_name" => "Example Fabrication LLC" })
    FormFill::FactsPack.new({ "applicant" => "Example Fabrication LLC", "audience" => [ "office_admin" ],
                              "facts" => facts.map { |key, value| { "key" => key, "value" => value, "source" => "test record" } } })
  end
end
