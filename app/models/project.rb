class Project < ApplicationRecord
  STATUSES = %w[backlog started paused completed cancelled].freeze
  ROADMAP_COMMITMENTS = %w[now next later].freeze

  enum :priority, { urgent: 0, high: 1, medium: 2, low: 3, no_priority: 4 }

  # Destroy versions are the team deleted feed's tombstones (see TeamDeletedFeed); update versions
  # feed the project activity API.
  has_paper_trail only: %i[name description status priority lead_id start_date due_date roadmap_commitment]

  belongs_to :team
  belongs_to :lead, class_name: 'User', optional: true
  has_many :issues, dependent: :nullify
  has_many :project_labels, dependent: :destroy
  has_many :labels, through: :project_labels
  has_many :comments, dependent: :destroy
  has_many :decisions, dependent: :destroy
  has_one :hourglass_channel_link,
          -> { project_channel },
          class_name: 'HourglassLink',
          foreign_key: :mtasks_project_id,
          inverse_of: :mtasks_project,
          dependent: :destroy
  has_many_attached :files

  scope :on_roadmap, -> { where.not(roadmap_commitment: nil) }
  scope :in_commitment, lambda { |commitment|
    where(roadmap_commitment: commitment).order(Arel.sql('due_date ASC NULLS LAST'), :id)
  }
  scope :on_teams, ->(teams) { where(team_id: teams.select(:id)) }
  scope :not_completed, -> { where("status IS DISTINCT FROM 'completed'") }

  validates :name, presence: true
  validates :status, inclusion: { in: STATUSES }, allow_nil: true
  validates :roadmap_commitment, inclusion: { in: ROADMAP_COMMITMENTS }, allow_nil: true

  normalizes :roadmap_commitment, with: lambda(&:presence)

  # update_columns skips timestamps, but these counts are in the API payload, so a change has to
  # move updated_at or an updated_since pull would never see it.
  def recalculate_velocity!
    counts = {
      velocity_score: issues.not_archived.where('completed_at >= ?', 14.days.ago).count,
      completed_issues_count: closed_issues(issues.not_archived).count,
      total_issues_count: issues.not_archived.count
    }
    counts[:updated_at] = Time.current if counts.any? { |attribute, value| self[attribute] != value }
    update_columns(counts)
  end

  def progress_percentage
    return 0 if total_issues_count.zero?

    (completed_issues_count.to_f / total_issues_count * 100).round
  end

  def effective_start_date
    start_date || issues.not_archived.where.not(started_at: nil).minimum(:started_at)&.to_date
  end

  def behind_schedule?
    effective_start = effective_start_date
    return false unless effective_start && due_date && due_date > effective_start

    total_days = (due_date - effective_start).to_f
    elapsed_days = ([Date.current, due_date].min - effective_start).to_f
    return false if elapsed_days <= 0

    expected = (elapsed_days / total_days * total_issues_count).round
    completed_issues_count < expected
  end

  def progress_chart_data
    project_issues = issues.not_archived
    return [] if project_issues.none?

    issue_dates = pluck_issue_dates(project_issues)
    sampled_days = chart_date_range(project_issues)

    sampled_days.map { |day| daily_snapshot(day, issue_dates) }
  end

  def expected_progress_line
    effective_start = effective_start_date
    project_issues = issues.not_archived
    total_days = effective_start && due_date ? (due_date - effective_start).to_f : 0
    return nil if total_days <= 0 || total_issues_count.zero? || project_issues.none?

    issue_dates = pluck_issue_dates(project_issues)
    chart_date_range(project_issues).map do |day|
      expected_progress_point(day, effective_start, total_days, issue_dates)
    end
  end

  private

  # Cancelled issues are resolved work, so they count toward completion alongside finished ones.
  def closed_issues(scope)
    scope.where.not(completed_at: nil).or(scope.where.not(canceled_at: nil))
  end

  # Cancelled issues land in "completed" (they're resolved) but not "started" unless real work began.
  def pluck_issue_dates(project_issues)
    project_issues.pluck(:created_at, :started_at, :completed_at, :canceled_at).map do |created, *timestamps|
      started, completed, canceled = timestamps.map { |t| t&.to_date }
      { created: created&.to_date, started: started, completed: [completed, canceled].compact.min }
    end
  end

  def chart_date_range(project_issues)
    chart_start = effective_start_date || project_issues.minimum(:created_at)&.to_date || created_at.to_date
    chart_end = [Date.current, due_date].compact.max
    days = (chart_start..chart_end).to_a
    sample_days(days, [days.length, 60].min)
  end

  def expected_progress_point(day, effective_start, total_days, issue_dates)
    scope_at_day = issue_dates.count { |d| d[:created] && d[:created] <= day }
    fraction = (day - effective_start).to_f.clamp(0, total_days) / total_days
    { date: day.iso8601, value: (scope_at_day * fraction).round(2) }
  end

  def daily_snapshot(day, issue_dates)
    {
      date: day.iso8601,
      scope: issue_dates.count { |d| d[:created] && d[:created] <= day },
      started: issue_dates.count { |d| d[:started] && d[:started] <= day },
      completed: issue_dates.count { |d| d[:completed] && d[:completed] <= day }
    }
  end

  def sample_days(days, target)
    return days if days.length <= target

    step = (days.length - 1).to_f / (target - 1)
    (0...target).map { |i| days[(i * step).round] }.uniq
  end
end
