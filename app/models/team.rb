class Team < ApplicationRecord
  # Associations
  belongs_to :workspace
  belongs_to :owner, class_name: 'User'
  has_many :team_memberships, dependent: :destroy
  has_many :users, through: :team_memberships
  has_many :lanes, dependent: :destroy
  has_many :projects, dependent: :destroy
  has_many :issues, dependent: :destroy
  has_many :recurring_issues, dependent: :destroy
  has_many :saved_views, dependent: :destroy
  has_many :labels, dependent: :destroy
  has_many :team_invitations, dependent: :destroy
  has_many :github_repository_subscriptions, dependent: :destroy
  has_many :github_installations, through: :workspace
  has_many :hourglass_channel_subscriptions, dependent: :destroy
  has_many :active_hourglass_channel_subscriptions, -> { active },
           class_name: 'HourglassChannelSubscription', inverse_of: false
  # The Hourglass servers this team has opted into. Link pickers and link creation resolve
  # integrations through this, never through the workspace.
  has_many :hourglass_integrations, -> { active }, through: :active_hourglass_channel_subscriptions
  has_many :hourglass_links, dependent: :destroy
  has_many :decisions, dependent: :destroy
  has_many :api_token_teams, dependent: :delete_all
  # Vektis.for reads this table directly rather than through the association: a settings save must
  # be visible to the very next emit, and a memoized has_one on a long-lived team object would not
  # be. Declared here so destroying a team takes its analytics credentials with it.
  has_one :vektis_integration, class_name: 'TeamVektisIntegration', dependent: :destroy

  # The team's own issues plus issues whose project belongs to the team (cross-team issues).
  # Every issue-scoped controller resolves a single issue through this, never `issues`.
  def reachable_issues
    Issue.where(team_id: id).or(Issue.where(project_id: projects.select(:id)))
  end

  # Projects offered by the issue list's project filter and group-by: the team's own projects plus
  # any other team's project that holds at least one of this team's issues.
  def filterable_projects
    Project.where(team_id: id).or(Project.where(id: issues.where.not(project_id: nil).select(:project_id)))
  end

  # Scopes
  scope :archived, -> { where.not(archived_at: nil) }
  scope :not_archived, -> { where(archived_at: nil) }

  # Validations
  validates :name, presence: true
  validates :identifier, presence: true, uniqueness: true, length: { in: 3..4 },
                         format: { with: /\A[A-Z0-9]+\z/, message: 'must be 3-4 uppercase letters or numbers' }

  # Callbacks
  before_validation :upcase_identifier
  before_validation :default_owner_to_workspace_owner
  after_create :create_default_lanes

  # Generate next issue number for this team
  def next_issue_number
    increment!(:issue_counter)
    issue_counter
  end

  # Archives the team and its own issues. Archiving a team that owns projects also pulls those projects
  # off other teams' live issues and recurring templates (each issue gets a normal history entry
  # authored by `actor`; no notifications). Archiving a home team leaves its issues' project links alone.
  def archive!(actor = nil)
    now = Time.current
    transaction do
      update!(archived_at: now)
      clear_foreign_project_links(actor)
      issues.not_archived.update_all(archived_at: now, updated_at: now)
    end
  end

  def subscribed_to_hourglass?(integration)
    integration.present? && hourglass_integrations.exists?(integration.id)
  end

  def owner?(user)
    user && owner_id == user.id
  end

  def admin?(user)
    return false unless user
    return true if owner?(user)

    team_memberships.where(user_id: user.id, role: TeamMembership.roles[:admin]).exists?
  end

  private

  def clear_foreign_project_links(actor)
    project_ids = projects.select(:id)
    PaperTrail.request(whodunnit: actor&.id&.to_s) do
      Issue.not_archived.where(project_id: project_ids).where.not(team_id: id).find_each do |issue|
        issue.project = nil
        IssueAssigneeDrop.call(issue)
        issue.save!
      end
    end
    RecurringIssue.where(project_id: project_ids).where.not(team_id: id).update_all(project_id: nil)
  end

  def upcase_identifier
    self.identifier = identifier&.upcase
  end

  def default_owner_to_workspace_owner
    self.owner ||= workspace&.owner
  end

  def create_default_lanes
    default_lanes = [
      { name: 'Backlog', position: 0, color: '#94a3b8', category: 'backlog' },
      { name: 'In Progress', position: 1, color: '#3b82f6', category: 'started' },
      { name: 'Done', position: 2, color: '#22c55e', category: 'completed' },
      { name: 'Cancelled', position: 3, color: '#ef4444', category: 'canceled' }
    ]

    default_lanes.each do |lane_attrs|
      lanes.create!(lane_attrs)
    end
  end
end
