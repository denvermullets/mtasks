class Issue < ApplicationRecord
  include IssueHierarchy

  has_paper_trail only: %i[title description lane_id priority estimate due_date assignee_id project_id
                           parent_issue_id team_id]

  enum :priority, { urgent: 0, high: 1, medium: 2, low: 3, no_priority: 4 }

  # Associations
  belongs_to :team
  belongs_to :lane
  belongs_to :project, optional: true
  belongs_to :creator, class_name: 'User', optional: true
  belongs_to :assignee, class_name: 'User', optional: true
  belongs_to :parent_issue, class_name: 'Issue', optional: true
  belongs_to :recurring_issue, optional: true
  has_many :sub_issues, class_name: 'Issue', foreign_key: :parent_issue_id, dependent: :nullify
  has_many :issue_labels, dependent: :destroy
  has_many :labels, through: :issue_labels
  has_many :comments, dependent: :destroy
  has_many :decisions, dependent: :destroy
  has_many :issue_pull_requests, dependent: :destroy
  has_many :pull_requests, through: :issue_pull_requests
  has_many :notifications, dependent: :destroy
  has_many :outgoing_references, class_name: 'IssueReference', foreign_key: :source_issue_id, dependent: :destroy
  has_many :incoming_references, class_name: 'IssueReference', foreign_key: :referenced_issue_id, dependent: :destroy
  # All link kinds; these own cleanup so deleting an issue removes relates/duplicates rows too.
  has_many :outgoing_links, class_name: 'IssueDependency', foreign_key: :blocking_issue_id, dependent: :destroy
  has_many :incoming_links, class_name: 'IssueDependency', foreign_key: :blocked_issue_id, dependent: :destroy
  has_many :blocking_dependencies, -> { blocks }, class_name: 'IssueDependency', foreign_key: :blocking_issue_id
  has_many :blocked_dependencies, -> { blocks }, class_name: 'IssueDependency', foreign_key: :blocked_issue_id
  has_many :blocked_issues, through: :blocking_dependencies, source: :blocked_issue
  has_many :blocking_issues, through: :blocked_dependencies, source: :blocking_issue
  has_many_attached :files

  # Validations
  validates :title, presence: true
  validates :team_number, presence: true, uniqueness: { scope: :team_id }

  # Callbacks
  before_validation :assign_team_number, on: :create
  after_create_commit :enqueue_velocity_recalculation!

  # Matches "VEK-529" or a bare "529", so an identifier search hits the
  # team_id/team_number index instead of scanning text columns. Prefix charset
  # tracks the team identifier format ([A-Z0-9]{3,4}).
  IDENTIFIER_SEARCH = /\A(?:([A-Za-z0-9]{3,4})-)?(\d+)\z/

  # Scopes
  scope :archived, -> { where.not(archived_at: nil) }
  scope :not_archived, -> { where(archived_at: nil) }
  scope :completed, -> { where.not(completed_at: nil) }
  scope :not_completed, -> { where(completed_at: nil) }
  scope :in_progress, -> { where.not(started_at: nil).where(completed_at: nil, canceled_at: nil) }
  scope :unresolved, -> { where(archived_at: nil, completed_at: nil, canceled_at: nil) }
  # Unresolved and not sitting in a completed/canceled lane (covers issues whose timestamps
  # predate the lane's category).
  scope :active, -> { unresolved.where.not(lane_id: Lane.unscoped.closed.select(:id)) }
  scope :due_on_or_before, ->(date) { where.not(due_date: nil).where(due_date: ..date) }
  scope :due_between, ->(from, to) { where(due_date: from..to) }
  scope :hot, -> { where(priority: %i[urgent high]) }
  # Every link kind with the issue on the other end, for the relations sidebar.
  scope :with_links, -> { includes(outgoing_links: :blocked_issue, incoming_links: :blocking_issue) }
  scope :matching_search, lambda { |term, include_description: false|
    term = term.to_s.strip
    next all if term.blank?

    if (prefix, number = term.match(IDENTIFIER_SEARCH)&.captures)
      scope = where(team_number: number)
      next prefix ? scope.joins(:team).where(teams: { identifier: prefix.upcase }) : scope
    end

    columns = include_description ? %w[issues.title issues.description] : %w[issues.title]
    where(columns.map { |column| "#{column} ILIKE :q" }.join(' OR '),
          q: "%#{ActiveRecord::Base.sanitize_sql_like(term)}%")
  }

  # Destroying, moving between teams and creating sub-issues need membership of the issue's own
  # team; a member of only a project's team may merely reach the issue. Web and API both ask this.
  def home_team_member?(user)
    user.teams.not_archived.exists?(id: team_id)
  end

  # The team that owns this issue's project, nil without one. It differs from `team` for a cross-team issue.
  def project_team
    project&.team
  end

  # Which team's URL opens this issue for someone on `member_team_ids`: the home team when they're in it,
  # else the project's team when they're in that (the issue opens through the reachable-issue lookup),
  # else nil. `via` lets a caller that already holds the project's team pass it.
  def opening_team(member_team_ids, via: project_team)
    [team, via].compact.find { |candidate| member_team_ids.include?(candidate.id) }
  end

  def identifier
    "#{team.identifier}-#{team_number}"
  end

  def complete!
    now = Time.current
    update(completed_at: now, started_at: started_at || now)
  end

  def cancel!
    update(canceled_at: Time.current)
  end

  def archive!
    update(archived_at: Time.current)
  end

  def start!
    update(started_at: Time.current) if started_at.nil?
  end

  def completed?
    completed_at.present?
  end

  def closed?
    completed_at.present? || canceled_at.present? || lane&.closed?
  end

  def time_in_current_status
    last_lane_change = versions.where('object_changes::text LIKE ?', '%"lane_id"%').order(:created_at).last
    started_at = last_lane_change&.created_at || created_at
    Time.current - started_at
  end

  # Timestamps follow the lane's category, so they only move when an issue crosses categories:
  # QA Verified -> Production deployed (both completed) keeps the original completed_at, and
  # bouncing back to a started lane clears it. started_at is set once and never reset; finishing
  # straight from backlog still means work was done, so completing sets it too (cancelling doesn't).
  def apply_lane_timestamps!
    return unless lane_id_changed?

    category = Lane.find_by(id: lane_id)&.category
    self.completed_at = category_timestamp(completed_at, category == 'completed')
    self.canceled_at = category_timestamp(canceled_at, category == 'canceled')
    self.started_at ||= completed_at || Time.current if %w[started completed].include?(category)
  end

  def remove_blocking_dependencies!
    blocking_dependencies.destroy_all if completed?
  end

  # relates links are symmetric, so the other issue can sit on either side.
  def related_issues
    Issue.where(id: outgoing_links.relates.select(:blocked_issue_id))
         .or(Issue.where(id: incoming_links.relates.select(:blocking_issue_id)))
  end

  def duplicate_of
    Issue.find_by(id: outgoing_links.duplicates.select(:blocked_issue_id))
  end

  def duplicated_by
    Issue.where(id: incoming_links.duplicates.select(:blocking_issue_id))
  end

  # Assigning label_ids on a persisted issue rewrites the join rows without touching the issue,
  # so incremental sync (updated_since) would miss it. Writers use this instead of a bare
  # assign_attributes so a label-only change still moves updated_at (explicit, no callback).
  def assign_attributes_touching_labels(attrs)
    previous_label_ids = label_ids
    assign_attributes(attrs)
    touch if persisted? && label_ids.sort != previous_label_ids.sort
  end

  def enqueue_velocity_recalculation!
    return unless saved_change_to_project_id? || saved_change_to_completed_at? || saved_change_to_archived_at?

    ProjectVelocityJob.perform_later(project_id) if project_id.present?
    return unless saved_change_to_project_id? && project_id_before_last_save.present?

    ProjectVelocityJob.perform_later(project_id_before_last_save)
  end

  private

  # Keeps an existing timestamp while the issue stays in the category, and clears it on the way out.
  def category_timestamp(current, in_category)
    in_category ? current || Time.current : nil
  end

  def assign_team_number
    return if team_number.present?

    self.team_number = team.next_issue_number
  end
end
