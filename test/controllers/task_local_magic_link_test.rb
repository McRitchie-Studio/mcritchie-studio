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

  # [component] task-magic-link-forever: the Local URL card uses the saved forever link,
  # labelled with the plain localhost path, so one click signs in, every time.
  test "[component] the Local URL card links the saved sign-in link under the plain local path" do
    saved = "http://localhost:4504/l/HkJjqSJgPpKpTEKX"
    task = Task.create!(title: "saved magic link task", stage: "building",
                        metadata: { "devops" => { "local_url" => "http://localhost:4504/admin/leads",
                                                  "local_magic_link" => saved } })

    get task_path(task.slug)

    assert_response :success
    assert_select "a[data-test='task-local-url-signed-in'][href='#{saved}']", text: "http://localhost:4504/admin/leads"
    assert_select "[data-test='task-local-url-sign-in-note']", text: /never expires/
    assert_select "a[href='http://localhost:4504/admin/leads']", count: 0
  end

  test "[component] a saved 24-hour link is labelled with its expiry" do
    task = Task.create!(title: "saved day link task", stage: "building",
                        metadata: { "devops" => { "local_url" => "http://localhost:4504/admin/leads",
                                                  "local_magic_link" => "http://localhost:4504/l/HkJjqSJgPpKpTEKX",
                                                  "local_magic_link_expires_at" => "2026-12-22T03:03:15Z" } })

    get task_path(task.slug)

    assert_select "[data-test='task-local-url-sign-in-note']", text: /expires Dec 21, 8:03 PM MST/
  end

  test "[component] the saved link keys are storable devops metadata, and blank clears them" do
    task = Task.create!(title: "saved link keys task", stage: "building",
                        metadata: { "devops" => { "local_url" => "http://localhost:4504/",
                                                  "local_magic_link" => "http://localhost:4504/l/HkJjqSJgPpKpTEKX" } })
    assert_equal "http://localhost:4504/l/HkJjqSJgPpKpTEKX", task.reload.devops_field("local_magic_link")

    task.update!(metadata: Task.merge_devops_into_metadata(task.metadata, { "local_magic_link" => "",
                                                                            "local_magic_link_expires_at" => "" }))
    assert_nil task.reload.devops_field("local_magic_link")
    assert_equal "http://localhost:4504/", task.devops_url("local")
  end
end
