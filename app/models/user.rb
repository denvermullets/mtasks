class User < ApplicationRecord
  include TeamAccess

  has_secure_password
  has_many :sessions, dependent: :destroy
  # Declared before api_tokens: hosts hold a foreign key to their token and must go first.
  has_many :hosts, dependent: :destroy
  has_many :device_exchange_codes, dependent: :delete_all
  has_many :api_tokens, dependent: :destroy

  AVAILABLE_THEMES = %w[
    default warm-paper cool-linen phosphor-amber phosphor-green
    dusk brutalist-newsprint muted-sage deep-navy warm-dusk
    ink ocean-floor ash chalk dusk-redux
  ].freeze

  AVAILABLE_FONTS = %w[
    ibm-plex-mono jetbrains-mono fira-code suse-mono
    roboto-mono atkinson-hyperlegible-mono
    inter ibm-plex-sans space-grotesk system
  ].freeze

  SETTINGS_DEFAULTS = {
    'appearance' => {
      'theme' => 'default',
      'font' => 'inter'
    },
    'team_order' => {
      'owned' => [],
      'joined' => []
    },
    'sidebar_groups' => []
  }.freeze

  SIDEBAR_GROUP_NAME_LIMIT = 40

  # The desktop sidebar's teams: the user's named groups (each a [group, teams] pair) followed by the
  # ungrouped owned and joined teams.
  SidebarLayout = Data.define(:groups, :owned, :joined)

  # Associations
  has_many :owned_workspaces, class_name: 'Workspace', foreign_key: :owner_id, dependent: :destroy
  has_many :team_memberships, dependent: :destroy
  has_many :teams, through: :team_memberships
  has_many :created_issues, class_name: 'Issue', foreign_key: :creator_id
  has_many :assigned_issues, class_name: 'Issue', foreign_key: :assignee_id
  has_many :comments, dependent: :destroy
  has_many :sent_invitations, class_name: 'TeamInvitation', foreign_key: :invited_by_id, dependent: :destroy
  has_many :notifications, dependent: :destroy
  has_many :dashboards, -> { ordered }, dependent: :destroy
  has_many :saved_views, -> { ordered }, dependent: :destroy

  # Validations
  validates :email, presence: true, uniqueness: true, format: { with: URI::MailTo::EMAIL_REGEXP }
  validates :name, presence: true

  normalizes :email, with: ->(e) { e.strip.downcase }

  def resolved_settings
    SETTINGS_DEFAULTS.deep_merge(settings || {})
  end

  def theme
    value = resolved_settings.dig('appearance', 'theme')
    AVAILABLE_THEMES.include?(value) ? value : 'default'
  end

  def font
    value = resolved_settings.dig('appearance', 'font')
    AVAILABLE_FONTS.include?(value) ? value : 'inter'
  end

  # IANA-backed Rails zone name (e.g. "Eastern Time (US & Canada)"); anything unrecognised reads as UTC.
  def time_zone
    value = resolved_settings['time_zone']
    ActiveSupport::TimeZone[value.to_s] ? value : 'UTC'
  end

  # The dashboard chosen as the landing page, or nil for the issues board. Scoped to the user's own
  # dashboards so a deleted (or foreign) id quietly falls back to the board.
  def home_dashboard
    id = resolved_settings['home_dashboard_id']
    id.present? ? dashboards.find_by(id: id) : nil
  end

  # The saved issues view chosen as the landing page. Like home_team, a view on an archived or
  # departed team (or a deleted view) falls back.
  def home_view
    id = resolved_settings['home_view_id']
    id.present? ? saved_views.where(team_id: teams.not_archived.select(:id)).find_by(id: id) : nil
  end

  # The team whose issues board is the landing page, or nil to follow the last-used team. Archived
  # teams and teams the user has left fall back the same way.
  def home_team
    id = resolved_settings['home_team_id']
    id.present? ? teams.not_archived.find_by(id: id) : nil
  end

  # The configured home page as {kind:, id:} (kind: team, saved_view or dashboard), nil when unset or
  # the target no longer resolves. Same precedence as home_path.
  def home_page
    if (dashboard = home_dashboard) then { kind: 'dashboard', id: dashboard.id }
    elsif (view = home_view) then { kind: 'saved_view', id: view.id }
    elsif (team = home_team) then { kind: 'team', id: team.id }
    end
  end

  HOME_KEYS = { 'team' => 'home_team_id', 'view' => 'home_view_id', 'dashboard' => 'home_dashboard_id' }.freeze
  # The API reports saved views as `saved_view`; the web form says `view`. Both mean the same thing.
  HOME_KIND_ALIASES = { 'saved_view' => 'view' }.freeze

  # Stores the landing page (kind: team, view/saved_view or dashboard) and clears the other two, or
  # clears it all when kind is blank. Returns false, saving nothing, when the kind is unknown or the
  # target is not one the user can reach: a team in `within_teams` (default: their non-archived
  # teams; the API passes the token's accessible teams), a saved view on one of those teams, or one
  # of their own dashboards.
  def set_home_page(kind, id, within_teams: teams.not_archived) # rubocop:disable Naming/PredicateMethod
    kind = HOME_KIND_ALIASES.fetch(kind.to_s, kind.to_s)
    key = HOME_KEYS[kind]
    return false if kind.present? && !(key && home_target?(kind, id, within_teams))

    new_settings = (settings || {}).except(*HOME_KEYS.values)
    new_settings[key] = id.to_i if key
    update!(settings: new_settings)
    true
  end

  # Where "/" and sign-in land: the home dashboard if one is set, then the home saved view, then the
  # pinned home team's issues board, then the preferred (last-used) team, then the first non-archived team.
  def home_path(preferred_team_id = nil)
    dashboard = home_dashboard
    return "/dashboards/#{dashboard.id}" if dashboard

    view = home_view
    return view.path if view

    team = home_team
    return "/teams/#{team.id}/issues" if team

    active_teams = teams.not_archived
    team_id = active_teams.exists?(id: preferred_team_id) ? preferred_team_id : active_teams.first&.id
    team_id ? "/teams/#{team_id}/issues" : '/teams/new'
  end

  def team_order
    raw = resolved_settings.fetch('team_order', {})
    {
      'owned' => Array(raw['owned']).map(&:to_i),
      'joined' => Array(raw['joined']).map(&:to_i)
    }
  end

  # Sort teams by the stored id order for a scope; teams not yet in the
  # order list are appended (stable) at the end.
  def order_teams(teams, scope)
    index = team_order.fetch(scope.to_s, []).each_with_index.to_h
    fallback = index.size
    teams.each_with_index.sort_by { |team, i| [index.fetch(team.id, fallback), i] }.map(&:first)
  end

  # User-defined sidebar groups, in display order. A group can hold any mix of owned and joined teams.
  def sidebar_groups
    Array(resolved_settings['sidebar_groups']).filter_map do |group|
      next unless group.is_a?(Hash) && group['id'].present?

      {
        'id' => group['id'].to_s,
        'name' => group['name'].to_s,
        'team_ids' => Array(group['team_ids']).map(&:to_i),
        'collapsed' => group['collapsed'] == true
      }
    end
  end

  # Renames and/or collapses one sidebar group, leaving every other group and setting untouched. Only
  # the keys passed are changed. Returns the updated group, or nil (saving nothing) when the id is unknown.
  def update_sidebar_group(id, **changes)
    groups = sidebar_groups
    group = groups.find { |g| g['id'] == id.to_s }
    return unless group

    group['name'] = changes[:name].to_s.strip.first(SIDEBAR_GROUP_NAME_LIMIT) if changes.key?(:name)
    group['collapsed'] = ActiveModel::Type::Boolean.new.cast(changes[:collapsed]) == true if changes.key?(:collapsed)
    update!(settings: (settings || {}).merge('sidebar_groups' => groups))
    group
  end

  def sidebar_layout(teams)
    by_id = teams.index_by(&:id)
    claimed = Set.new
    groups = sidebar_groups.map do |group|
      [group, group['team_ids'].filter_map { |id| by_id[id] if claimed.add?(id) }]
    end
    owned, joined = teams.reject { |team| claimed.include?(team.id) }.partition { |team| team.owner?(self) }
    SidebarLayout.new(groups: groups, owned: order_teams(owned, :owned), joined: order_teams(joined, :joined))
  end

  def personal_workspace
    owned_workspaces.first || owned_workspaces.create!(name: "#{name}'s workspace")
  end

  private

  def home_target?(kind, id, within_teams)
    scope = case kind
            when 'team' then within_teams
            when 'view' then saved_views.where(team_id: within_teams.select(:id))
            else dashboards
            end
    scope.exists?(id: id)
  end
end
