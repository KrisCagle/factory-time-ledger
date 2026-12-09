require "test_helper"

# The per-ticket metrics report: human time (as drafts would attribute it),
# agent time and cost, and rework, for one person over a date range.
class TicketMetricsTest < ActiveSupport::TestCase
  D = Date.new(2026, 11, 10)

  setup do
    @person = Person.for_email!("kris@example.com")
    @t = Time.zone.parse("#{D} 09:00")
  end

  def ingest(key, type, minute, data: {})
    EventIngest.call(event_payload("jira_key" => key, "batch_id" => nil, "event_type" => type,
                                   "occurred_at" => (@t + minute.minutes).iso8601, "person_email" => @person.email, "data" => data))
  end

  def agent_run(key, stage, from_min, to_min, cost)
    ingest(key, "stage_claimed", from_min, data: { "stage_id" => "#{key}-#{stage}", "stage_type" => stage })
    ingest(key, "stage_completed", to_min, data: { "stage_id" => "#{key}-#{stage}", "stage_type" => stage, "cost_usd" => cost })
  end

  def track(key, from_min, to_min)
    item = WorkItem.find_by!(jira_key: key)
    AttentionSpan.create!(person: @person, work_item: item, activity: "review",
                          started_at: @t + from_min.minutes, last_seen_at: @t + to_min.minutes)
  end

  def report(from: D, to: D) = TicketMetrics.new(person: @person, from:, to:).report

  test "a ticket's human time, agent cost and rework rate" do
    agent_run("CRB-1", "implement", 0, 60, 3.25)
    ingest("CRB-1", "human_review_changes_requested", 90)
    agent_run("CRB-1", "rework", 95, 125, 1.00)
    ingest("CRB-1", "human_review_approved", 150)
    track("CRB-1", 85, 100)   # reviewing, while the rework run starts
    track("CRB-1", 145, 150)  # approving

    row = report.rows.find { |r| r.jira_key == "CRB-1" }
    assert_equal 20 * 60, row.hands_on_seconds
    assert_equal 85 * 60, row.factory_seconds # 60 + 30 of runs, less the 5 minutes tracked by hand
    assert_equal 105 * 60, row.human_seconds
    assert_equal 90 * 60, row.agent_seconds
    assert_equal BigDecimal("4.25"), row.agent_cost_usd
    assert_equal 2, row.agent_runs
    assert_equal 2, row.review_rounds
    assert_equal 1, row.rework_loops
    assert_equal Rational(1, 2), row.rework_rate
  end

  test "human time matches what the drafts are built from" do
    agent_run("CRB-1", "implement", 0, 60, 1)
    track("CRB-1", 70, 100)
    row = report.rows.first
    drafted = DayAttribution.new(person: @person, date: D).write_drafts!.sum(&:total_seconds)
    assert_equal drafted, row.human_seconds
  end

  test "only counts what happened in the range" do
    agent_run("CRB-1", "implement", 0, 60, 2)
    assert_equal 1, report.rows.size
    assert_empty report(from: D + 1, to: D + 7).rows
  end

  test "sent hours come from drafts sent to Harvest" do
    agent_run("CRB-1", "implement", 0, 60, 2)
    TimeDraft.create!(person: @person, work_item: WorkItem.find_by!(jira_key: "CRB-1"), spent_on: D, activity: "development",
                      hours: 1.0, status: "sent", harvest_time_entry_id: 1)
    assert_equal BigDecimal("1.0"), report.rows.first.sent_hours
  end

  test "a finished ticket with no recorded approval counts one passing review" do
    agent_run("CRB-2", "implement", 0, 30, 1)
    ingest("CRB-2", "pipeline_completed", 40)
    row = report.rows.first
    assert_equal 1, row.review_rounds
    assert_equal 0, row.rework_rate
  end

  test "ranges are capped" do
    metrics = TicketMetrics.new(person: @person, from: D, to: D + 400)
    assert_equal D + (TicketMetrics::MAX_DAYS - 1), metrics.to
  end

  test "works with demo data" do
    DemoData.load!
    person = Person.find_by!(email: "demo.developer@example.com")
    report = TicketMetrics.new(person:, from: Date.current - 7, to: Date.current).report
    assert report.totals.tickets.positive?
    assert report.totals.agent_cost_usd.positive?
    assert report.totals.rework_loops.positive?
  end
end
