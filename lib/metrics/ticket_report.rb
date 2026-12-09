# Metrics::TicketReport turns per-ticket figures for a date range into the
# per-ticket metrics report: human time, agent time and cost, and rework.
# Plain Ruby, like Attribution::Engine, so it can be tested on its own
# (test/lib/ticket_report_test.rb). TicketMetrics gathers the figures.
#
# Definitions:
#
# - Human time is the person's time on the ticket as the ledger attributes it:
#   hands-on time (tracked on the ticket, plus its share of batch overhead)
#   plus factory time (the factory working the ticket while the person was
#   free to do other things). It's what the Harvest drafts are built from.
# - A review round is one time a human reviewed the ticket's work: each
#   "changes requested" (a rework loop) and each approval. A ticket marked
#   done with no recorded approval counts one passing round.
# - Rework rate is rework loops / review rounds. Across tickets it's total
#   loops / total rounds, so a ticket reviewed many times weighs more.
# - First-pass rate is the share of reviewed tickets with no rework loop.
require "bigdecimal"

module Metrics
  class TicketReport
    Input = Struct.new(:work_item_id, :jira_key, :summary, :project, :status,
                       :hands_on_seconds, :factory_seconds, :sent_hours,
                       :agent_seconds, :agent_cost_usd, :agent_runs,
                       :rework_loops, :approvals, :done_in_range, keyword_init: true)

    Row = Struct.new(:work_item_id, :jira_key, :summary, :project, :status,
                     :hands_on_seconds, :factory_seconds, :human_seconds, :sent_hours,
                     :agent_seconds, :agent_cost_usd, :agent_runs,
                     :review_rounds, :rework_loops, :rework_rate, keyword_init: true) do
      def reworked? = rework_loops.positive?
      def reviewed? = review_rounds.positive?
    end

    Totals = Struct.new(:tickets, :hands_on_seconds, :factory_seconds, :human_seconds, :sent_hours,
                        :agent_seconds, :agent_cost_usd, :agent_runs,
                        :review_rounds, :rework_loops, :rework_rate,
                        :tickets_reviewed, :tickets_reworked, :first_pass_rate,
                        :agent_cost_per_ticket, :human_seconds_per_ticket, keyword_init: true)

    CSV_HEADERS = [
      "Ticket", "Summary", "Project", "Status",
      "Hands-on hours", "Factory hours", "Human hours", "Sent to Harvest (hours)",
      "Agent hours", "Agent cost (USD)", "Agent runs",
      "Review rounds", "Rework loops", "Rework rate"
    ].freeze

    attr_reader :rows, :totals

    def self.call(inputs) = new(inputs)

    def initialize(inputs)
      @rows = inputs.map { |input| build_row(input) }
                    .reject { |row| empty?(row) }
                    .sort_by { |row| [-row.human_seconds, -row.agent_cost_usd, row.jira_key.to_s] }
      @totals = build_totals
    end

    # [[header...], [row...], ..., [totals...]] for CSV export.
    def to_table
      body = rows.map do |r|
        [r.jira_key, r.summary, r.project, r.status,
         hours(r.hands_on_seconds), hours(r.factory_seconds), hours(r.human_seconds), r.sent_hours.to_f.round(2),
         hours(r.agent_seconds), r.agent_cost_usd.round(2).to_f, r.agent_runs,
         r.review_rounds, r.rework_loops, percent(r.rework_rate)]
      end
      t = totals
      footer = ["Total (#{t.tickets} tickets)", nil, nil, nil,
                hours(t.hands_on_seconds), hours(t.factory_seconds), hours(t.human_seconds), t.sent_hours.to_f.round(2),
                hours(t.agent_seconds), t.agent_cost_usd.round(2).to_f, t.agent_runs,
                t.review_rounds, t.rework_loops, percent(t.rework_rate)]
      [CSV_HEADERS, *body, footer]
    end

    # The table as CSV text (RFC 4180: comma-separated, CRLF line ends, fields
    # with commas, quotes or line breaks quoted). Starts with a byte-order mark
    # so Excel opens it as UTF-8. Cells starting with = + - @ are prefixed
    # with ' so spreadsheet apps don't run them as formulas.
    def to_csv
      "\uFEFF" + to_table.map { |row| row.map { |cell| csv_cell(cell) }.join(",") }.join("\r\n") + "\r\n"
    end

    def self.rate(numerator, denominator)
      return nil unless denominator.to_i.positive?

      numerator.to_r / denominator
    end

    private

      def build_row(input)
        loops = input.rework_loops.to_i
        passes = [input.approvals.to_i, input.done_in_range ? 1 : 0].max
        rounds = loops + passes
        hands_on = input.hands_on_seconds.to_i
        factory = input.factory_seconds.to_i
        Row.new(
          work_item_id: input.work_item_id, jira_key: input.jira_key, summary: input.summary,
          project: input.project, status: input.status,
          hands_on_seconds: hands_on, factory_seconds: factory, human_seconds: hands_on + factory,
          sent_hours: decimal(input.sent_hours),
          agent_seconds: input.agent_seconds.to_i, agent_cost_usd: decimal(input.agent_cost_usd),
          agent_runs: input.agent_runs.to_i,
          review_rounds: rounds, rework_loops: loops, rework_rate: self.class.rate(loops, rounds)
        )
      end

      def empty?(row)
        row.human_seconds.zero? && row.agent_seconds.zero? && row.agent_cost_usd.zero? &&
          row.agent_runs.zero? && row.review_rounds.zero? && row.sent_hours.zero?
      end

      def build_totals
        count = rows.size
        reviewed = rows.count(&:reviewed?)
        reworked = rows.count(&:reworked?)
        loops = rows.sum(&:rework_loops)
        rounds = rows.sum(&:review_rounds)
        cost = rows.sum(BigDecimal("0"), &:agent_cost_usd)
        human = rows.sum(&:human_seconds)
        Totals.new(
          tickets: count,
          hands_on_seconds: rows.sum(&:hands_on_seconds), factory_seconds: rows.sum(&:factory_seconds),
          human_seconds: human, sent_hours: rows.sum(BigDecimal("0"), &:sent_hours),
          agent_seconds: rows.sum(&:agent_seconds), agent_cost_usd: cost, agent_runs: rows.sum(&:agent_runs),
          review_rounds: rounds, rework_loops: loops, rework_rate: self.class.rate(loops, rounds),
          tickets_reviewed: reviewed, tickets_reworked: reworked,
          first_pass_rate: self.class.rate(reviewed - rows.count { |r| r.reviewed? && r.reworked? }, reviewed),
          agent_cost_per_ticket: count.positive? ? cost / count : BigDecimal("0"),
          human_seconds_per_ticket: count.positive? ? human / count : 0
        )
      end

      def decimal(value) = value.nil? || value.to_s.empty? ? BigDecimal("0") : BigDecimal(value.to_s)

      def csv_cell(cell)
        text = cell.nil? ? "" : cell.to_s
        text = "'#{text}" if cell.is_a?(String) && text.match?(/\A[=+\-@]/)
        text.match?(/[",\r\n]/) ? %("#{text.gsub('"', '""')}") : text
      end

      def hours(seconds) = (seconds.to_i / 3600.0).round(2)

      def percent(rate) = rate.nil? ? nil : (rate * 100).to_f.round(1)
  end
end

