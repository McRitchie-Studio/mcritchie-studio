# frozen_string_literal: true

module FormFill
  # Step 4: the filled copy -> a named Drive folder; returns the link.
  #
  # Always a NEW file, never an update: a draft a person has since edited in
  # Drive is not replaced. The upload goes through Workspace::DriveClient,
  # whose every call sets supports_all_drives, so the folder may be in a shared
  # drive. `subject` is the Workspace user the upload is made as.
  module Filer
    TYPES = {
      ".xls" => "application/vnd.ms-excel",
      ".xlsx" => "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
      ".xlsm" => "application/vnd.ms-excel.sheet.macroEnabled.12",
      ".docx" => "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
      ".pdf" => "application/pdf"
    }.freeze
    FOLDER_ID = /\A[A-Za-z0-9_-]{10,}\z/
    SUBJECT = /\A[^@\s]+@[^@\s]+\.[^@\s]+\z/

    module_function

    # client: anything with Workspace::DriveClient#files_create; built from
    # `subject` when not given (needs the Rails app).
    def call(path:, folder_id:, subject:, name: nil, client: nil)
      raise Error, "no such file: #{path}" unless File.file?(path)
      raise Error, "--drive-folder is a Drive folder id" unless FOLDER_ID.match?(folder_id.to_s)
      raise Error, "--subject is the Workspace address to upload as" unless SUBJECT.match?(subject.to_s)

      type = TYPES[File.extname(path).downcase] or raise Unsupported, "the engine files .xls, .xlsx, .docx and .pdf"
      client ||= Workspace::DriveClient.new(subject: subject)
      file = client.files_create(name: name || File.basename(path), parents: [ folder_id ],
                                 body: FormFill.read_file(path), content_type: type)
      { "id" => file.id, "name" => file.name, "link" => file.web_view_link }
    end
  end
end
