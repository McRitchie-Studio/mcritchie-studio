# One form a person sent the bot in a one-to-one chat, and what the chat knows
# about it between turns (AgentMessages::FormFlow; epic cw-forms-chat, piece 4).
#
# THE KEY IS THE CHAT AND THE PERSON, not a thread key: a Teams personal chat
# has no thread roots, so every message there has its own thread_key. A person
# has at most one OPEN form per chat; a new upload replaces it.
#
#   planning  a model run is owed: the first plan, or a new one after answers
#   asking    the reply listed questions; the person's next message answers them
#   filed     the filled copy is in the Drive folder; drive_link names it
#   closed    ended without a copy (closed_reason: replaced, cancelled,
#             unreadable, fill_failed, upload_unconfirmed, too_large, stale)
#
# `state` is ENCRYPTED (Active Record Encryption, as Fact#value): it holds the
# checked plan, whose fills are company facts, and the person's answers.
#   "plan"     the last plan FormFill::Plan::Validator passed
#   "asked"    the open questions as last numbered for the person
#   "answers"  [{ "seq", "n", "question", "addresses", "text", "source",
#                 "person_id", "message_id", "at" }]: what the person said, with
#               the person as the source. Never written to a Fact here.
#   "file_now" the person said to file it as it is
#   "filing"   the message whose copy is being uploaded; still there on a later
#              turn, the upload was never confirmed and is not repeated
#   "reply"    the reply to last_message_id, so a repeated complete is the same
class FormThread < ApplicationRecord
  STATUSES = %w[planning asking filed closed].freeze
  OPEN = %w[planning asking].freeze
  # An open form nobody has touched for this long is no longer waited on.
  STALE_AFTER = 7.days

  belongs_to :person, class_name: "AgentPerson"
  belongs_to :source_message, class_name: "AgentMessage"

  encrypts :state
  self.filter_attributes += %i[state]

  validates :status, inclusion: { in: STATUSES }
  validates :channel, :channel_ref, :filename, :blob_key, :form_sha256, presence: true

  scope :open, -> { where(status: OPEN).where("form_threads.updated_at > ?", STALE_AFTER.ago) }
  scope :for_chat, ->(channel:, channel_ref:, person:) { where(channel: channel.to_s, channel_ref: channel_ref.to_s, person: person) }

  # The person's open form in this chat, newest first, or nil.
  def self.open_in(channel:, channel_ref:, person:)
    return nil if person.nil?

    for_chat(channel: channel, channel_ref: channel_ref, person: person).open.order(id: :desc).first
  end

  def open? = OPEN.include?(status) && updated_at > STALE_AFTER.ago
  def filed? = status == "filed"

  # The decrypted state, as a Hash. Write it back whole with #data=.
  def data
    @data ||= begin
      parsed = state.present? ? JSON.parse(state) : {}
      parsed.is_a?(Hash) ? parsed : {}
    rescue JSON::ParserError
      {}
    end
  end

  def data=(hash)
    @data = hash
    self.state = JSON.generate(hash)
  end

  def reload(*)
    @data = nil
    super
  end

  def answers = Array(data["answers"])
  def asked = Array(data["asked"])
  def plan = data["plan"].is_a?(Hash) ? data["plan"] : nil

  def close!(reason)
    update!(status: "closed", closed_reason: reason.to_s)
  end

  # The uploaded form's stored blob (the private chat bucket). It is only ever
  # read: the filled copy is built from its bytes and filed elsewhere.
  def blob = ActiveStorage::Blob.find_by!(key: blob_key)
end
