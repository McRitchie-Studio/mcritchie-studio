module AgentMessages
  # THE FORMS CHAT (epic cw-forms-chat, piece 4; lib/form_fill/README.md,
  # "The forms chat"). A listed sender, or Alex McRitchie, sends the
  # bot a form in a one-to-one Teams chat. The bot fills a COPY from the
  # company's fact records, asks what the records cannot answer, and files the
  # copy in a Drive folder when nothing is left to ask.
  #
  #   upload        TeamsIngest stores the file; code reads its fields
  #                 (FormFill::Extract) and opens a FormThread (planning)
  #   plan run      bin/dispatcher claims the row, reads the prompt from the
  #                 row's context (#context_for) and runs ONE no-tools model run
  #   complete      the run's text comes back to #complete!. Code checks it
  #                 (FormFill::Plan::Validator) and writes the reply:
  #                 what was filled, numbered questions, the owner's list (asking)
  #   answers       the person's next message is split by number in code
  #                 (Answers), stored on the thread with the person as source,
  #                 and the plan runs again with the answers as facts
  #   filed         with no question open, code fills the copy (FormFill::Fill),
  #                 uploads it (FormFill::Filer) and replies with the link
  #
  # WHAT THE MODEL MAY DO: propose. It has no tools, it never sees the file,
  # and its text is never posted: every reply is written by Reply from the
  # checked plan. A form row is never answered by a soul's Responder; if a
  # worker sends anything but a plan, the person reads a code-written line.
  #
  # WHAT THE SENDER MAY DO: send a form and answer its questions. The grant is
  # Answerers#forms_row?; this class decides which message is a form turn
  # (#turn) and TeamsIngest marks the row. Nothing here gives a tool, a soul or
  # a board read.
  #
  # NEVER FILLED: a signature or initials, a date beside a signature, a sworn
  # or certified statement, an ownership statement, an agreement box. Those
  # fields come back as one "for Alex McRitchie" list (FormFill::Classify is
  # the floor; the model may add to it, never remove).
  class FormFlow
    CHANNEL = "teams".freeze
    # The envelope key that marks a row as a form turn; its value is the thread's id.
    MARK = "form_thread".freeze
    # What a person may send as a form. A .doc and a PDF are named here so the
    # person reads a plain "cannot be read" line, not silence.
    EXTENSIONS = %w[xls xlsx doc docx pdf].freeze
    # Rounds of answers before the copy is filed with what it has.
    MAX_TURNS = 5
    # Plan runs that came back unreadable before the form is given up.
    MAX_FAILURES = 2
    CANCEL = /\A\W*(?:cancel|stop|never ?mind|forget it)\W*\z/i
    FILE_NOW = /\A\W*(?:file it(?: as it is| as is| now)?|file as is|done|that'?s all|skip(?: the rest)?)\W*\z/i
    ACTOR = "form-flow".freeze

    # The records cannot give a pack: a config value is unset, the encryption
    # key is missing, or no fact names the applicant.
    class NotReady < StandardError; end

    # One message's part in the flow: a form upload, or a reply to an open form.
    Turn = Struct.new(:kind, :thread, :file, keyword_init: true) do
      def upload? = kind == :upload
    end
    # A copy that is due to be filed: what #file! needs, decided under the lock.
    Filing = Struct.new(:plan, :open, :sensitive, :capped, keyword_init: true)
    # What #file! did: the reply, the thread's changes, and whether the form may be filed again.
    Outcome = Struct.new(:reply, :summary, :changes, :again, keyword_init: true)
    TRY_AGAIN = "The form is still open: say \"file it\" to try again.".freeze
    # What code read from the upload before the rows are written.
    Prepared = Struct.new(:extraction, :refusal, :filename, :blob_key, keyword_init: true)

    # The Drive client for an upload, from the acting subject. Tests replace it.
    class_attribute :drive_client, default: ->(subject) { Workspace::DriveClient.new(subject: subject) }
    # The facts source: anything with #pack and #sensitive_keys. Tests may replace it.
    class_attribute :records, default: ->(forms, answers) { Records.new(forms, answers) }

    def initialize(answerers: Answerers.current)
      @answerers = answerers
    end

    # The forms block of config/agent_answerers.yml, or nil when there is none.
    def forms = @answerers.respond_to?(:forms) ? @answerers.forms : nil

    # Whether `message` is a form row: on Teams, one-to-one, marked by the ingest.
    def self.row?(message)
      message.channel.to_s == CHANNEL && message.envelope.to_h["conversation_type"] == "personal" &&
        message.envelope.to_h[MARK].present?
    end

    def self.code_replied?(message) = message.status == "completed" && message.run_meta.to_h["form"] == "code"

    # THE TURN RULE. The message is a form turn only when all of these hold:
    #   - the flow is configured and every value it needs is set
    #   - the chat is one-to-one with the bot
    #   - the sender is the owner, or a listed sender
    #   - it carries a form file, or the sender has a form open in this chat
    # `named`: the text opens by addressing a soul. The OWNER then gets that
    # soul, as always; a listed sender has no soul to address, so their
    # message stays with the form.
    def turn(event, person, named: false)
      config = forms
      return nil unless config&.ready? && person && event["conversation_type"] == "personal"

      owner = person.role == "owner"
      return nil unless owner || config.sender?(event["user"])
      return nil if owner && named

      file = self.class.form_file(event)
      return Turn.new(kind: :upload, file: file) if file

      thread = FormThread.open_in(channel: CHANNEL, channel_ref: event["channel"], person: person)
      thread && event["text"].present? ? Turn.new(kind: :reply, thread: thread) : nil
    end

    # The first uploaded file that could be a form, or nil.
    def self.form_file(event)
      Array(event["files"]).find do |file|
        next false unless file.is_a?(Hash) && file["contentType"].to_s.casecmp?(TeamsFiles::CONTENT_TYPE)

        content = file["content"].is_a?(Hash) ? file["content"] : {}
        EXTENSIONS.include?((content["fileType"].presence || File.extname(file["name"].to_s).delete_prefix(".")).to_s.downcase)
      end
    end

    # Before the rows exist, outside any transaction: code reads the uploaded
    # form's fields. `files` is TeamsFiles' result for the message. Returns a
    # Prepared (an extraction, or the line that says why there is none), or nil
    # for a reply.
    def prepare(turn, files)
      return nil unless turn&.upload?

      name = (turn.file["name"].presence || "file").to_s[0, 200]
      file_id = (turn.file["content"].is_a?(Hash) ? turn.file["content"]["uniqueId"] : nil).to_s
      blobs = Array(files&.blobs)
      # TeamsFiles stamps each blob with the file's own id; the name is the fallback.
      blob = blobs.find { |candidate| file_id.present? && candidate.metadata.to_h.dig("teams", "file").to_s == file_id } ||
             blobs.find { |candidate| candidate.filename.to_s == name }
      if blob.nil?
        why = Array(files&.skipped).find { |skip| skip["filename"] == name }&.fetch("reason", nil) || "it was not stored"
        return Prepared.new(filename: name, refusal: "I could not take **#{Reply.plain(name)}**: #{why}.")
      end

      extraction = extract(blob.download, name)
      if extraction["fields"].empty?
        return Prepared.new(filename: name, refusal: "I read **#{Reply.plain(name)}** and found no blanks to fill in it.")
      end

      Prepared.new(filename: name, extraction: extraction, blob_key: blob.key)
    rescue FormFill::Error => e
      Prepared.new(filename: name, refusal: "I could not read **#{Reply.plain(name)}**: #{Reply.plain(e.message, 300)}. Nothing was filled.")
    end

    # Inside the ingest's transaction, once the row exists: open the thread for
    # an upload, or take a reply. A row that still needs a plan run is marked
    # and left `received` for bin/dispatcher; one that code can answer alone is
    # completed here (the caller queues its reply after the commit).
    def receive!(message, person, turn, prepared)
      turn.upload? ? open!(message, person, prepared) : reply!(message, person, turn.thread)
    end

    # The context a worker reads for a form row, INSTEAD of a soul's memory
    # bundle: the plan prompt, or run false when no model run is owed (the
    # person said "file it", or the records cannot give a pack). nil when
    # `message` is not a form row.
    def context_for(message)
      thread = thread_of(message) or return nil

      base = { "thread" => thread.id, "run" => false }
      return { "form" => base } unless thread.open? && !thread.data["file_now"] && !thread.data["filing"] && thread.last_message_id != message.id

      prompt = FormFill::Plan.new(extraction: thread.extraction, facts: pack(thread)).prompt
      { "form" => base.merge("run" => true, "prompt" => prompt) }
    rescue NotReady, FormFill::Error
      { "form" => base }
    end

    # The worker's complete for a form row. `model_text` is the plan run's
    # reply (a proposal, checked here) and is never posted. HOLDER-ONLY, as
    # AgentMessage#complete!. Returns :completed or :already_completed.
    def complete!(message, worker:, model_text:, run: {}, actor: nil)
      worker = worker.to_s.strip
      thread = thread_of(message) or raise AgentMessage::Refused.new("message #{message.id} has no form thread", code: "NO_FORM_THREAD")
      return :already_completed if message.status == "completed" && message.claimed_by == worker && worker.present?
      unless message.claimed? && message.claimed_by == worker && worker.present?
        raise AgentMessage::Refused.new("message #{message.id} is #{message.status}; only the worker holding the claim may complete it",
                                        code: "NOT_HOLDER")
      end

      reply, summary = advance!(thread, message, model_text)
      outcome = message.code_completed!(worker: worker, response_text: reply, action_summary: summary, actor: actor || ACTOR,
                                        run: run, meta: { "form" => "flow" })
      AgentMessageReplyJob.perform_later(message.id) if outcome == :completed
      outcome
    end

    private

    # A file the engine trips over is a damaged file to its sender, who must
    # hear so: no row exists yet, so a raise here would end in silence. The
    # fault is recorded for us. A failed DOWNLOAD is not caught: the job retries.
    def extract(bytes, name)
      FormFill::Extract.bytes(bytes, name: name)
    rescue FormFill::Error
      raise
    rescue StandardError => e
      ErrorLog.capture!(e)
      raise FormFill::Unsupported, "the file is damaged, or is not a form I can read"
    end

    def thread_of(message)
      self.class.row?(message) ? FormThread.find_by(id: message.envelope[MARK]) : nil
    end

    def pack(thread)
      config = forms or raise NotReady, "the forms flow is not configured"
      self.class.records.call(config, thread.answers).pack
    end

    def mark!(message, thread)
      message.update!(envelope: message.envelope.merge(MARK => thread.id))
    end

    def code_reply!(message, text, summary)
      message.code_answered!(text, summary: summary, meta: { "form" => "code" }, actor: ACTOR)
    end

    def open!(message, person, prepared)
      return code_reply!(message, prepared.refusal, "form: not read") if prepared.refusal

      FormThread.for_chat(channel: CHANNEL, channel_ref: message.channel_ref, person: person).where(status: FormThread::OPEN)
                .find_each { |older| older.close!("replaced") }
      thread = FormThread.create!(channel: CHANNEL, channel_ref: message.channel_ref, person: person, source_message: message,
                                  status: "planning", filename: prepared.filename, blob_key: prepared.blob_key, form_sha256: prepared.extraction["sha256"],
                                  extraction: prepared.extraction)
      mark!(message, thread)
    end

    def reply!(message, person, thread)
      thread.with_lock do
        next mark!(message, thread) unless thread.open? # closed since the turn was read: #advance! says so
        # A copy is being uploaded, or was when a process died: whether it is in
        # the folder is not known here, so nothing closes, answers or re-runs the form.
        next code_reply!(message, filing_line(Reply.plain(thread.filename)), "form: filing") if thread.data["filing"]

        if CANCEL.match?(message.content)
          thread.close!("cancelled")
          next code_reply!(message, "Stopped. **#{Reply.plain(thread.filename)}** was not filed, and the form you sent is unchanged.", "form: cancelled")
        end

        data = thread.data
        if FILE_NOW.match?(message.content) && thread.plan
          data = data.merge("file_now" => true)
        else
          data = data.merge("answers" => thread.answers + Answers.entries(thread, message, person))
          thread.turns += 1
        end
        thread.data = data
        thread.status = "planning"
        thread.save!
        mark!(message, thread)
      end
    end

    # One step of the thread for `message`, once: a repeated complete (the
    # worker's retry) gets the reply the first one wrote, and no second upload.
    #
    # THE UPLOAD IS OUTSIDE THE LOCK, after a "filing" mark is committed. A
    # process that dies between the upload and the save leaves the mark, so the
    # retry says "look in the folder" and never files a second copy.
    def advance!(thread, message, model_text)
      filing = nil
      done = thread.with_lock do
        if thread.last_message_id == message.id && thread.data["reply"].present?
          next [ thread.data["reply"], thread.data["summary"] ]
        end

        # Whether or not the form is still open: one replaced since has a copy to look for too.
        result = thread.data["filing"] && !thread.filed? ? unconfirmed(thread) : step(thread, model_text)
        next settle!(thread, message, *result) unless result.is_a?(Filing)

        filing = result
        thread.data = thread.data.merge("filing" => message.id)
        thread.save!
        nil
      end
      return done if done

      outcome = file!(thread, filing)
      thread.with_lock do
        # A form replaced or closed during the upload is not opened again.
        again = outcome.again && thread.open?
        thread.assign_attributes(outcome.changes) if again || !outcome.again
        # The mark outlives an upload nobody confirmed, so no later row can say "send it again".
        thread.data = thread.data.except("file_now", *("filing" unless outcome.changes[:closed_reason] == "upload_unconfirmed"))
        settle!(thread, message, [ outcome.reply, (TRY_AGAIN if again) ].compact.join(" "), outcome.summary)
      end
    end

    def settle!(thread, message, reply, summary)
      thread.data = thread.data.merge("reply" => reply, "summary" => summary)
      thread.last_message_id = message.id
      thread.save!
      [ reply, summary ]
    end

    def unconfirmed(thread)
      thread.status = "closed"
      thread.closed_reason = "upload_unconfirmed"
      [ unconfirmed_line(Reply.plain(thread.filename)), "form: upload_unconfirmed" ]
    end

    def unconfirmed_line(name)
      "I filled a copy of **#{name}**, but the upload to the folder did not confirm. Look in the folder before you send the form again."
    end

    def filing_line(name)
      "I was already filing the copy of **#{name}**, so it may be in the folder. Look there first. If it is not there in a few minutes, send the form again."
    end

    # The next reply, or the Filing when the copy is due.
    def step(thread, model_text)
      name = Reply.plain(thread.filename)
      unless thread.open?
        return [ "**#{name}** is no longer open (#{thread.closed_reason || thread.status}). Send the form again to start over.", "form: closed" ]
      end

      records = self.class.records.call(forms || raise(NotReady, "the forms flow is not configured"), thread.answers)
      sensitive = records.sensitive_keys
      return filing(thread, thread.plan, thread.asked, sensitive) if thread.data["file_now"] && thread.plan

      before = thread.plan
      pack = records.pack
      plan = FormFill::Plan.call(extraction: thread.extraction, facts: pack, runner: ->(_prompt) { model_text.to_s })
      plan = Redaction.new(pack.facts.select { |fact| sensitive.include?(fact.key) }.map(&:value)).call(plan, thread.extraction["fields"])
      open = Answers.still_open(plan["questions"], thread.answers)
      thread.data = thread.data.merge("plan" => plan, "asked" => open, "failures" => 0)
      capped = thread.turns >= MAX_TURNS
      return filing(thread, plan, open, sensitive, capped: capped && open.any?) if open.empty? || capped

      thread.status = "asking"
      known = Array(before&.fetch("fills", nil)).map { |fill| fill["address"] }
      fresh = plan["fills"].reject { |fill| known.include?(fill["address"]) }
      [ Reply.draft(thread, plan, before ? fresh : plan["fills"], open, sensitive, first: before.nil?), "form: draft, #{open.size} question(s)" ]
    rescue NotReady => e
      thread.status = "closed"
      thread.closed_reason = "not_ready"
      [ "I cannot fill **#{name}** yet: #{e.message}. Nothing was filled. #{Reply::OWNER} needs to set this up.", "form: records not ready" ]
    rescue FormFill::Unsupported => e
      thread.status = "closed"
      thread.closed_reason = "too_large"
      [ "I could not fill **#{name}**: #{Reply.plain(e.message, 300)}. Nothing was filed. Please send it to #{Reply::OWNER}.", "form: too large" ]
    rescue FormFill::Refused => e
      unreadable_plan(thread, name, e)
    end

    # The run came back as something that is not a plan. The person reads one
    # code-written line; the model's own words are never shown.
    def unreadable_plan(thread, name, error)
      failures = thread.data["failures"].to_i + 1
      thread.data = thread.data.merge("failures" => failures)
      Rails.logger.warn("[form-flow] thread #{thread.id}: unreadable plan (#{error.message[0, 120]})")
      if failures >= MAX_FAILURES
        thread.status = "closed"
        thread.closed_reason = "plan_failed"
        return [ "I could not work out **#{name}** after #{failures} tries, so I stopped. Nothing was filed. Please send it to #{Reply::OWNER}.", "form: plan failed" ]
      end

      thread.status = "asking"
      [ "I could not work out **#{name}** this time. Send any reply and I will try once more, or say \"cancel\".", "form: plan unreadable" ]
    end

    # The Filing for a plan, or the closing reply when it filled nothing.
    def filing(thread, plan, open, sensitive, capped: false)
      return Filing.new(plan: plan, open: open, sensitive: sensitive, capped: capped) if plan["fills"].any?

      thread.status = "closed"
      thread.closed_reason = "nothing_filled"
      [ [ "The company records answered none of the blanks in **#{Reply.plain(thread.filename)}**, so I filed nothing.", Reply.owner_only(plan) ]
          .compact.join("\n\n"), "form: nothing to fill" ]
    end

    # Files the copy and says what happened. It writes no row: #advance! does,
    # under the lock. Nothing but the upload is inside the rescues, so a fault
    # after it can never be told as "nothing was filed".
    def file!(thread, due)
      filed = try_upload(thread, due.plan)
      return filed if filed.is_a?(Outcome)

      Outcome.new(reply: Reply.filed(thread, due.plan, due.plan["fills"], due.open, due.sensitive, filed["link"], capped: due.capped),
                  summary: "form: filed",
                  changes: { status: "filed", closed_reason: nil, drive_file_id: filed["id"].to_s, drive_link: filed["link"].to_s, filed_at: Time.current })
    end

    # Filer's result, or the Outcome of a failure. Nothing filed for certain and
    # worth another try (Drive refused it, or a fault before the upload) leaves
    # the form open. A copy that cannot be written, or an upload that may have
    # landed, closes it.
    def try_upload(thread, plan)
      name = Reply.plain(thread.filename)
      upload_copy(thread, plan)
    rescue FormFill::NotFiled => e
      ErrorLog.capture!(e.cause || e)
      refused("I filled a copy of **#{name}**, but could not file it. #{Reply.plain(e.message, 300)}. #{Reply::OWNER} needs to check the folder.")
    rescue FormFill::Error => e
      ErrorLog.capture!(e.cause || e)
      if e.message.include?("may have landed")
        return Outcome.new(reply: unconfirmed_line(name), summary: "form: upload_unconfirmed",
                           changes: { status: "closed", closed_reason: "upload_unconfirmed" })
      end

      Outcome.new(reply: "I could not write the filled copy of **#{name}**: #{Reply.plain(e.message, 300)}. Nothing was filed, and the form you sent is unchanged.",
                  summary: "form: fill_failed", changes: { status: "closed", closed_reason: "fill_failed" })
    rescue StandardError => e
      ErrorLog.capture!(e)
      refused("Something went wrong before I could file the copy of **#{name}**. Nothing was filed.")
    end

    def refused(reply)
      Outcome.new(reply: reply, summary: "form: not filed", changes: { status: "asking" }, again: true)
    end

    # FormFill::Filer wraps every fault of the upload itself, so any other
    # StandardError out of here came before it.
    def upload_copy(thread, plan)
      config = forms
      extension = FormFill::Document::FORMATS.fetch(thread.extraction["format"].to_s.to_sym)
      copy_name = "#{Attachments.safe_name(File.basename(thread.filename, '.*')).presence || 'form'} - FILLED#{extension}"
      Dir.mktmpdir("form-thread-#{thread.id}-") do |dir|
        source = File.join(dir, "original#{extension}")
        File.binwrite(source, thread.blob.download)
        out = File.join(dir, "copy#{extension}")
        FormFill::Fill.call(source: source, plan: plan, out: out)
        FormFill::Filer.call(path: out, folder_id: config.drive_folder, subject: config.drive_subject, name: copy_name,
                             client: self.class.drive_client.call(config.drive_subject))
      end
    end
  end
end
