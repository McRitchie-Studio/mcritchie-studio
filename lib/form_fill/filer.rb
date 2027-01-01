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
      raise NotFiled, "The Drive folder id is not valid (--drive-folder). Nothing was filed" unless FOLDER_ID.match?(folder_id.to_s)
      raise NotFiled, "The address to upload as is not valid (--subject). Nothing was filed" unless SUBJECT.match?(subject.to_s)

      type = TYPES[File.extname(path).downcase] or raise Unsupported, "the engine files .xls, .xlsx, .docx and .pdf"
      client ||= Workspace::DriveClient.new(subject: subject)
      sign_in(client)
      file = upload(client, name || File.basename(path), folder_id, FormFill.read_file(path), type)
      { "id" => file.id, "name" => file.name, "link" => file.web_view_link }
    end

    # DriveClient builds its login on first use. Built here, before the create,
    # a credential it refuses is a certain "nothing was filed".
    def sign_in(client)
      client.service if client.respond_to?(:service)
    rescue StandardError
      raise NotFiled, "The Google account that uploads could not sign in. Nothing was filed"
    end

    # A create is not retried, because it may have landed. A 4xx, or a refused
    # sign-in, is an answer: nothing was written (NotFiled). Any other failure is
    # reported as uncertain: look in the folder before running `file` again.
    def upload(client, name, folder_id, body, type)
      client.files_create(name: name, parents: [ folder_id ], body: body, content_type: type)
    rescue StandardError => e
      raise if e.is_a?(Error)
      raise NotFiled, "Google Drive refused the upload (#{refusal(e)}). Nothing was filed" if refusal(e)

      raise Error, "the upload did not confirm (#{e.class}). It may have landed: look in the folder before you run file again"
    end

    # What Drive said no with, or nil when the failure is not a refusal. Read by
    # shape and name: the engine does not load Google's library itself.
    def refusal(error)
      return "the account could not sign in" if error.class.name.to_s.match?(/AuthorizationError\z/)

      status = error.respond_to?(:status_code) ? error.status_code.to_i : 0
      return nil unless (400..499).cover?(status) && status != 408

      { 403 => "403: no permission to write to the folder, or its storage is full", 404 => "404: the folder was not found" }.fetch(status, status.to_s)
    end
  end
end
