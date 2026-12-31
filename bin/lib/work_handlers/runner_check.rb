# frozen_string_literal: true

# The runner-check kind: proves that a job travels from the hub to a Mac and
# back. No Claude run, no network, no file.
module WorkHandlers
  module RunnerCheck
    def self.call(_item) = { "ok" => true }
  end
end
