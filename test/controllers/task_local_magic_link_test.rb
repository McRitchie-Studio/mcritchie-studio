require "test_helper"

# [component] The task page's Magic Link card (task qa-start-and-magic-link): beside the
# Local URL card, its own Magic Link card to the hub's local_review hop, which asks the local server
# to mint a single-use link and lands the operator signed in on the demo page. Its Mint
# button fetches the JSON mint (data-mint) so the card can show the whole URL.
class TaskLocalMagicLinkTest < ActionDispatch::IntegrationTest
  setup { log_in_as(users(:alex)) }

  test "[component] a task with a local URL gets its own Magic Link card to the local_review hop" do
    task = Task.create!(title: "magic link tile task", stage: "building",
                        metadata: { "devops" => { "local_url" => "http://localhost:4504/client-logos/kie.svg" } })

    get task_path(task.slug)

    assert_response :success
    assert_select "a[href='http://localhost:4504/client-logos/kie.svg']", text: "http://localhost:4504/client-logos/kie.svg"
    assert_select "[data-test='task-magic-link-card'][data-mint='http://localhost:4504/_studio/local_review.json?return_to=%2Fclient-logos%2Fkie.svg']" do
      assert_select "p", text: "Magic Link"
      assert_select "button[data-test='task-magic-link-mint']", text: "Mint link"
      assert_select "a[data-test='task-local-magic-link'][href='#{local_review_task_path(task.slug)}']",
                    text: "Open the demo signed in"
    end
  end

  test "[component] no Magic Link card without a local URL" do
    task = Task.create!(title: "no local url task", stage: "building",
                        metadata: { "devops" => { "qa_url" => "https://qa.example.test/x" } })

    get task_path(task.slug)

    assert_response :success
    assert_select "[data-test='task-magic-link-card']", count: 0
    assert_select "[data-test='task-local-magic-link']", count: 0
  end
end
