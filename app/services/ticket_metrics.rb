# Gathers the per-ticket figures for one person over a date range and builds
# the metrics report (Metrics::TicketReport, in lib/metrics).
#
# - Human time runs the same attribution the Harvest drafts use, day by day,
#   without writing anything, so the report matches what would be drafted.
# - "Sent to Harvest" is the hours on drafts actually sent for those days.
# - Agent time, cost and runs are agent runs that started in the range.
# - Rework loops and approvals are review events in the range, whoever made them.
class TicketMetrics
  MAX_DAYS = 92

  attr_reader :person, :from, :to

  def initialize(person:, from:, to:)
    @person = person
    @from = from
    @to = [to, from + (MAX_DAYS - 1)].min
  end

  def range = from.in_time_zone.beginning_of_day..to.in_time_zone.end_of_day
  def days = (to - from).to_i + 1

  def report
    @report ||= Metrics::TicketReport.call(inputs)
  end

  def inputs
    ids = (human_time.keys + sent_hours.keys + agent_figures.keys + event_counts.keys).uniq
    items = WorkItem.where(id: ids).includes(:project).index_by(&:id)
    ids.filter_map do |id|
      item = items[id]
      next unless item

      human = human_time.fetch(id, { hands_on: 0, factory: 0 })
      agent = agent_figures.fetch(id, { seconds: 0, cost: 0, runs: 0 })
      events = event_counts.fetch(id, {})
      Metrics::TicketReport::Input.new(
        work_item_id: id, jira_key: item.jira_key, summary: item.summary, project: item.project&.name || item.project&.repo,
        status: item.status,
        hands_on_seconds: human[:hands_on], factory_seconds: human[:factory], sent_hours: sent_hours.fetch(id, 0),
        agent_seconds: agent[:seconds], agent_cost_usd: agent[:cost], agent_runs: agent[:runs],
        rework_loops: events.fetch("human_review_changes_requested", 0),
        approvals: events.fetch("human_review_approved", 0),
        done_in_range: events.fetch("pipeline_completed", 0).positive?
      )
    end
  end

  private

    # { work_item_id => { hands_on:, factory: } } in seconds
    def human_time
      @human_time ||= begin
        totals = Hash.new { |h, k| h[k] = { hands_on: 0, factory: 0 } }
        if person
          (from..to).each do |date|
            DayAttribution.new(person:, date:).lines.each do |line|
              totals[line.work_item_id][:hands_on] += line.direct_seconds + line.overhead_seconds
              totals[line.work_item_id][:factory] += line.factory_seconds
            end
          end
        end
        totals.to_h
      end
    end

    # { work_item_id => hours }
    def sent_hours
      @sent_hours ||= if person
                        TimeDraft.where(person:, spent_on: from..to, status: "sent").group(:work_item_id).sum(:hours)
                      else
                        {}
                      end
    end

    # { work_item_id => { seconds:, cost:, runs: } }
    def agent_figures
      @agent_figures ||= AgentRun.where(started_at: range).group_by(&:work_item_id).transform_values do |runs|
        { seconds: runs.sum(&:seconds), cost: runs.sum { |r| r.cost_usd.to_d }, runs: runs.size }
      end
    end

    # { work_item_id => { event_type => count } }
    def event_counts
      @event_counts ||= PipelineEvent
                        .where(occurred_at: range, event_type: %w[human_review_changes_requested human_review_approved pipeline_completed])
                        .group(:work_item_id, :event_type).count
                        .each_with_object(Hash.new { |h, k| h[k] = {} }) { |((id, type), n), acc| acc[id][type] = n }
                        .to_h
    end
end
