# The per-ticket metrics report: human time, agent time and cost, and rework,
# for the person picked in the header, over a date range. Also as CSV to share.
class ReportsController < ApplicationController
  PRESETS = {
    "this_week" => "This week",
    "last_week" => "Last week",
    "last_30_days" => "Last 30 days",
    "this_month" => "This month",
    "last_month" => "Last month"
  }.freeze

  def show
    @from, @to = date_range
    @metrics = TicketMetrics.new(person: current_person, from: @from, to: @to)
    @to = @metrics.to
    @report = @metrics.report

    respond_to do |format|
      format.html
      format.csv do
        send_data @report.to_csv, type: "text/csv; charset=utf-8", filename: csv_filename
      end
    end
  end

  private

    def date_range
      today = Date.current
      case params[:preset]
      when "this_week" then [today.beginning_of_week, today]
      when "last_week" then [today.prev_week.beginning_of_week, today.prev_week.end_of_week]
      when "last_30_days" then [today - 29, today]
      when "this_month" then [today.beginning_of_month, today]
      when "last_month" then [today.prev_month.beginning_of_month, today.prev_month.end_of_month]
      else
        from = parse_date(params[:from]) || today.beginning_of_week
        to = parse_date(params[:to]) || today
        to < from ? [to, from] : [from, to]
      end
    end

    def parse_date(value)
      Date.iso8601(value.to_s)
    rescue Date::Error
      nil
    end

    def csv_filename
      who = current_person&.name.to_s.parameterize.presence || "everyone"
      "ticket-metrics-#{who}-#{@from.iso8601}-to-#{@to.iso8601}.csv"
    end
end
