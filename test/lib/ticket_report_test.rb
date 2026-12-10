# Runs without Rails or a database:
#   ruby -Ilib test/lib/ticket_report_test.rb
require "minitest/autorun"
require_relative "../../lib/metrics/ticket_report"

class TicketReportTest < Minitest::Test
  def input(key, **overrides)
    Metrics::TicketReport::Input.new(
      work_item_id: key.hash, jira_key: key, summary: "#{key} summary", project: "Acme", status: "in_progress",
      hands_on_seconds: 0, factory_seconds: 0, sent_hours: 0, agent_seconds: 0, agent_cost_usd: 0, agent_runs: 0,
      rework_loops: 0, approvals: 0, done_in_range: false, **overrides
    )
  end

  def report(*inputs) = Metrics::TicketReport.call(inputs)

  def test_human_time_is_hands_on_plus_factory_time
    row = report(input("A-1", hands_on_seconds: 1800, factory_seconds: 3600)).rows.first
    assert_equal 5400, row.human_seconds
  end

  def test_rework_rate_is_loops_over_review_rounds
    row = report(input("A-1", rework_loops: 1, approvals: 1)).rows.first
    assert_equal 2, row.review_rounds
    assert_equal Rational(1, 2), row.rework_rate
  end

  def test_a_done_ticket_without_a_recorded_approval_counts_one_passing_round
    row = report(input("A-1", rework_loops: 2, done_in_range: true, agent_runs: 1)).rows.first
    assert_equal 3, row.review_rounds
    assert_equal Rational(2, 3), row.rework_rate
  end

  def test_an_approval_and_done_are_not_counted_twice
    row = report(input("A-1", approvals: 1, done_in_range: true)).rows.first
    assert_equal 1, row.review_rounds
    assert_equal 0, row.rework_rate
  end

  def test_an_unreviewed_ticket_has_no_rework_rate
    row = report(input("A-1", agent_seconds: 600)).rows.first
    assert_equal 0, row.review_rounds
    assert_nil row.rework_rate
  end

  def test_tickets_with_nothing_in_the_range_are_left_out
    assert_empty report(input("A-1")).rows
  end

  def test_totals_weigh_rework_by_review_rounds_and_count_first_pass_tickets
    r = report(
      input("A-1", rework_loops: 3, approvals: 1, agent_cost_usd: "4.50", hands_on_seconds: 3600),
      input("A-2", approvals: 1, agent_cost_usd: "1.50", factory_seconds: 1800),
      input("A-3", agent_seconds: 300)
    )
    t = r.totals
    assert_equal 3, t.tickets
    assert_equal 5, t.review_rounds
    assert_equal 3, t.rework_loops
    assert_equal Rational(3, 5), t.rework_rate
    assert_equal 2, t.tickets_reviewed
    assert_equal 1, t.tickets_reworked
    assert_equal Rational(1, 2), t.first_pass_rate
    assert_equal BigDecimal("6.00"), t.agent_cost_usd
    assert_equal BigDecimal("2.00"), t.agent_cost_per_ticket
    assert_equal 5400, t.human_seconds
  end

  def test_rows_are_sorted_by_human_time_then_cost
    r = report(input("A-1", agent_cost_usd: "9"), input("A-2", hands_on_seconds: 60), input("A-3", hands_on_seconds: 600))
    assert_equal %w[A-3 A-2 A-1], r.rows.map(&:jira_key)
  end

  def test_table_has_a_header_rows_and_a_totals_line_in_hours_and_percent
    table = report(input("A-1", hands_on_seconds: 5400, factory_seconds: 1800, agent_seconds: 3600, agent_cost_usd: "2.105",
                         rework_loops: 1, approvals: 1, sent_hours: "1.75")).to_table
    assert_equal Metrics::TicketReport::CSV_HEADERS, table.first
    assert_equal ["A-1", "A-1 summary", "Acme", "in_progress", 1.5, 0.5, 2.0, 1.75, 1.0, 2.11, 0, 2, 1, 50.0], table[1]
    assert_equal "Total (1 tickets)", table.last.first
    assert_equal 50.0, table.last.last
  end

  def test_empty_report
    r = report
    assert_equal 0, r.totals.tickets
    assert_nil r.totals.rework_rate
    assert_nil r.totals.first_pass_rate
    assert_equal 2, r.to_table.size
  end

  def test_csv_quotes_fields_and_neutralizes_formulas
    csv = report(input("A-1", summary: 'Fix "export", then =SUM(A1)', hands_on_seconds: 3600)).to_csv
    assert csv.start_with?("\uFEFFTicket,Summary,")
    line = csv.split("\r\n")[1]
    assert_equal %(A-1,"Fix ""export"", then =SUM(A1)",Acme,in_progress,1.0,0.0,1.0,0.0,0.0,0.0,0,0,0,), line
    formula = report(input("A-2", summary: "=HYPERLINK(1)", hands_on_seconds: 60)).to_csv.split("\r\n")[1]
    assert_includes formula, ",'=HYPERLINK(1),"
  end
end
