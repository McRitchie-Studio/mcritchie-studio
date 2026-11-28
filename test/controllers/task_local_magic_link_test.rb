require "test_helper"

# [component] The task page's Local URL tile (task qa-start-and-magic-link): beside the
# raw local URL, a Magic Link to the hub's local_review hop, which asks the local server
# to mint a single-use link and lands the operator signed in on the demo page.
class TaskLocalMagicLinkTest < ActionDispatch::IntegrationTest
  setup { log_in_as(users(:alex)) }

  test "[component] the Local URL tile carries a Magic Link to the local_review hop" do
    task = Task.create!(title: "magic link tile task", stage: "building",
                        metadata: { "devops" => { "local_url" => "http://localhost:4504/client-logos/kie.svg" } })

    get task_path(task.slug)

    assert_response :success
    assert_select "a[href='http://localhost:4504/client-logos/kie.svg']", text: "http://localhost:4504/client-logos/kie.svg"
    assert_select "a[data-test='task-local-magic-link'][href='#{local_review_task_path(task.slug)}']", text: "Magic Link"
  end

  test "[component] no Magic Link without a local URL, and none on the QA tile" do
    task = Task.create!(title: "no local url task", stage: "building",
                        metadata: { "devops" => { "qa_url" => "https://qa.example.test/x" } })

    get task_path(task.slug)

    assert_response :success
    assert_select "[data-test='task-local-magic-link']", count: 0
  end
end
