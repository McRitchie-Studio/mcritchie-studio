# frozen_string_literal: true

module MarketingKit
  # The Process Standard template (task cw-process-standard-template; Alex McRitchie 2026-11-28: "This is the
  # template I will ask my team to use to create standard processes"). The proposal's look: a photo cover with the
  # process name, then purpose and scope, roles, safety and PPE, materials, the numbered procedure, quality and
  # acceptance, records and references, and the revision history with sign-off. Built when the spec has a
  # process_standard section; its dark: true adds the Dark tone. Every default below is a [field]; the spec may
  # replace any list (a shop's own PPE, say).
  class ProcessStandardTemplate < WordTemplate
    KIND = :process

    def payload
      ps = @spec.process_standard || {}
      number = ps[:number_format] || "#{@spec.short}-PS-000"
      frame(cover: @spec.slot(:process_cover), about: @spec.slot(:process_cover)).merge(
        kind: "process",
        motto: ps[:motto]&.upcase || @spec.proposal[:motto]&.upcase,
        header: "PROCESS STANDARD  [#{number}]",
        focus: focus(ps[:photo_focus], %i[cover]),
        headings: HEADINGS,
        cover: { number: number, label: "PROCESS STANDARD", title: "[Process name]",
                 subtitle: "[One line: what this process makes sure of]",
                 meta: [["PROCESS NO.", "[#{number}]"], ["OWNER", "[Name, role]"], ["EFFECTIVE", "[Month D, YYYY]"], ["REVISION", "[0]"]] },
        process: DEFAULTS.to_h { |k, v| [k, ps.fetch(k, v)] }
      )
    end

    HEADINGS = { purpose: ["Purpose & scope", "What this process is for"], roles: ["Roles", "Who does what"],
                 safety: ["Safety & PPE", "Before you start"], materials: ["Materials & equipment", "What you need"],
                 procedure: ["Procedure", "The steps"], quality: ["Quality & acceptance", "How we know it is right"],
                 records: ["Records & references", "What we keep"],
                 revision: ["Revision & approval", "Change history and sign-off"] }.freeze

    DEFAULTS = {
      purpose: "[Why this process exists: the result it makes sure of, every time.]",
      in_scope: ["[The work, sites or products this process covers]"],
      out_of_scope: ["[What it does not cover, and where to look instead]"],
      roles: [["Process owner", "[Name]", "Keeps this standard current and approves changes"],
              ["Performs the work", "[Name or crew]", "[Carries out the steps below]"],
              ["Checks the work", "[Name]", "[Inspects and signs off the result]"]],
      hazards: ["[A hazard: what could hurt someone, and how this process controls it]", "[Another hazard and its control]"],
      ppe: ["[PPE item]", "[PPE item]", "[PPE item]"],
      materials: [["[Item]", "[Grade, size or model]", "[0]"], ["[Item]", "[Grade, size or model]", "[0]"],
                  ["[Tool or machine]", "[Model, settings]", "[0]"]],
      steps: [["[First action: one action per step]", "[Role]"], ["[Next action]", "[Role]"], ["[Next action]", "[Role]"],
              ["[Next action]", "[Role]"], ["[Check the result against the acceptance criteria]", "[Role]"],
              ["[Clean up and file the records]", "[Role]"]],
      steps_note: "Copy a row to add a step. Keep one action per step, in the order it is done.",
      quality: [["Inspection", "[What is checked, by whom, and when]"],
                ["Test", "[Any test, such as pressure or x-ray, and the standard it follows]"],
                ["Acceptance criteria", "[What a pass looks like: measurable where possible]"]],
      records: [["[Record, e.g. inspection sheet]", "[Folder or system]", "[X years]"], ["[Record]", "[Folder or system]", "[X years]"]],
      references: ["[Code, standard or related process]"],
      revisions: [["0", "[Month D, YYYY]", "Initial release", "[Name]"]],
      approval_line: "Approved for use from the effective date on the cover.",
      approvers: %w[Author Reviewer Approver]
    }.freeze
  end
end
