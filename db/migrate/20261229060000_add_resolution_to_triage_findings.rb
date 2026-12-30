# How a triage finding left the inbox, and why (task one-context-builder). The
# inbox was write-only: 136 findings open, none ever closed, because the one way
# out besides a promote was a bare dismiss that recorded no reason. A close now
# says which way it went and carries its reason (TriageFinding#close!,
# Triage::CloseOut, `bin/rails triage:close_out`).
#
#   resolution       string  nullable. resolved | folded | expired; NULL on an
#                            open finding, a promoted one, and every dismiss
#                            recorded before this column.
#   resolution_note  text    nullable. The reason, required with a resolution.
class AddResolutionToTriageFindings < ActiveRecord::Migration[8.1]
  def change
    add_column :triage_findings, :resolution, :string
    add_column :triage_findings, :resolution_note, :text
  end
end
