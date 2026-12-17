class NotificationService < Service
  # An unread issue_created/issues_created row updated within this window absorbs the next creation.
  ROLLUP_WINDOW = 10.minutes
  CREATED_ACTIONS = %w[issue_created issues_created].freeze

  def initialize(issue:, actor:, action:, version: nil, comment: nil)
    @issue = issue
    @actor = actor
    @action = action
    @version = version
    @comment = comment
  end

  def call
    return notify_admins_of_creation if @action == 'issue_created'

    new_assignee = reassigned_user
    notify(new_assignee, 'changed_assignee') if new_assignee
    (recipients - [new_assignee]).each { |recipient| notify(recipient, @action) }
  end

  # Entry point for "issue was created already assigned". Skips unassigned issues and self-assignment.
  def self.notify_assigned(issue:, actor:)
    return unless issue.assignee_id && actor && issue.assignee_id != actor.id

    NotificationJob.perform_later(issue_id: issue.id, actor_id: actor.id, action: 'assigned')
  end

  # Entry point for "issue was created": tells the team's admins, rolling bursts up into one row.
  def self.notify_issue_created(issue:, actor:)
    return unless issue && actor

    NotificationJob.perform_later(issue_id: issue.id, actor_id: actor.id, action: 'issue_created')
  end

  # True when the version reassigns the issue, regardless of which action action_for_version picked.
  def self.assignee_changed?(version)
    (version&.object_changes || {}).key?('assignee_id')
  end

  def self.action_for_version(version)
    changes = version.object_changes || {}

    if changes.key?('lane_id') then 'changed_status'
    elsif changes.key?('assignee_id') then 'changed_assignee'
    elsif changes.key?('priority') then 'changed_priority'
    else 'updated'
    end
  end

  private

  # Every team admin (owner included, deduped) except the actor and the assignee, who gets `assigned`.
  def creation_recipients
    team = @issue.team
    admin_ids = team.team_memberships.admin.select(:user_id)
    User.where(id: admin_ids).or(User.where(id: team.owner_id))
        .where.not(id: [@actor.id, @issue.assignee_id].compact)
  end

  def notify_admins_of_creation
    creation_recipients.find_each { |admin| notify_or_roll_up(admin) }
  end

  def notify_or_roll_up(admin)
    Notification.transaction do
      existing = rollup_candidates(admin).lock.first
      existing ? roll_up(existing) : notify(admin, 'issue_created')
    end
  end

  def rollup_candidates(admin)
    Notification.unread.joins(:issue)
                .where(user: admin, action: CREATED_ACTIONS, issues: { team_id: @issue.team_id })
                .where(updated_at: ROLLUP_WINDOW.ago..).order(updated_at: :desc)
  end

  def roll_up(notification)
    count = notification.group_count + 1
    team_name = @issue.team.name
    message = if notification.actor_id == @actor.id && !mixed_rollup?(notification)
                "#{@actor.name} created #{count} issues in #{team_name}"
              else
                "#{count} issues were created in #{team_name}"
              end
    notification.update!(action: 'issues_created', group_count: count, issue: @issue,
                         actor: @actor, message: message)
    notification.deliver_live('notification.updated')
  end

  # Once creators differ the message switches to the "N issues were created" form and stays there.
  def mixed_rollup?(notification)
    notification.message.match?(/\A\d+ issues were created/)
  end

  def notify(recipient, action)
    Notification.create!(
      user: recipient, actor: @actor, issue: @issue, version_id: @version&.id,
      comment: @comment, action: action, message: build_message(action)
    ).deliver_live('notification.created')
  end

  # When a save both changes something else (e.g. lane) and reassigns, the new assignee gets the
  # assignment notification instead of the main-action one, so they learn the issue is theirs.
  def reassigned_user
    return unless %w[changed_status changed_priority updated].include?(@action)
    return unless self.class.assignee_changed?(@version)

    user = assignee
    user if user && user != @actor && recipients.include?(user)
  end

  def recipients
    return [assignee].compact.reject { |u| u == @actor } if @action == 'assigned'

    users = []
    users << @issue.creator if @issue.creator
    users << assignee if assignee
    users.concat(commenters) if @action == 'commented'
    users.uniq.reject { |u| u == @actor }
  end

  # Everyone who has commented on the issue, so a reply reaches the whole conversation.
  def commenters
    User.where(id: @issue.comments.select(:user_id)).to_a
  end

  # The assignee as of @version, not the live one: jobs run async, so the issue may have been reassigned
  # since. Without a version (comments, create-time assignment) the live assignee is correct.
  def assignee
    return @issue.assignee unless @version

    @assignee ||= User.find_by(id: assignee_id_at_version)
  end

  # Issue only tracks changes via object_changes (no reify): this version's own assignee change wins,
  # otherwise the next later reassignment's old value is what the issue held at this version.
  def assignee_id_at_version
    own = (@version.object_changes || {})['assignee_id']
    return own.last if own

    later = PaperTrail::Version.where(item_type: 'Issue', item_id: @issue.id).where('id > ?', @version.id)
                               .where("object_changes->'assignee_id' IS NOT NULL").order(:id).first
    later ? later.object_changes['assignee_id'].first : @issue.assignee_id
  end

  def build_message(action)
    identifier = @issue.identifier
    return "#{@actor.name} assigned you #{identifier}" if action == 'assigned'

    return "#{@actor.name} created #{identifier}" if action == 'issue_created'

    desc = action_description(action)
    "#{@actor.name} #{desc} on #{identifier}"
  end

  def action_description(action)
    case action
    when 'commented' then 'commented'
    when 'changed_status' then version_field_description('lane_id', method(:lane_names))
    when 'changed_assignee' then version_field_description('assignee_id', method(:assignee_names))
    when 'changed_priority' then version_field_description('priority', method(:priority_labels))
    else 'updated'
    end
  end

  def version_field_description(field, name_resolver)
    changes = @version&.object_changes
    return "changed #{field.chomp('_id')}" unless changes&.key?(field)

    old_val, new_val = changes[field]
    old_name, new_name = name_resolver.call(old_val, new_val)
    "changed #{field.chomp('_id')} from #{old_name} to #{new_name}"
  end

  def lane_names(old_val, new_val)
    [
      Lane.find_by(id: old_val)&.name || 'Unknown',
      Lane.find_by(id: new_val)&.name || 'Unknown'
    ]
  end

  def assignee_names(old_val, new_val)
    [
      User.find_by(id: old_val)&.name || 'Unassigned',
      User.find_by(id: new_val)&.name || 'Unassigned'
    ]
  end

  def priority_labels(old_val, new_val)
    [
      old_val&.to_s&.titleize || 'None',
      new_val&.to_s&.titleize || 'None'
    ]
  end
end
