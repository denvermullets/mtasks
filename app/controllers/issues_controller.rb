class IssuesController < ApplicationController
  include FormCollections
  include MentionNotifying
  include IssueIndexFilters
  include IssueRelationGuards

  before_action :require_team!
  before_action :set_issue, only: %i[show edit update destroy card]
  before_action :authorize_issue_modification!, only: %i[edit update destroy]
  before_action :require_home_team_member!, only: %i[destroy]
  before_action :load_display_options, only: %i[index]
  # Included below the filters above: its before_action must run after set_issue.
  include VektisIssueTracking
  # Also below set_issue: set_form_team reads @issue.
  include IssueFormTeamSwitching

  def index
    base_issues = current_team.issues.not_archived.includes(
      :lane, :project, :labels, :assignee, :pull_requests,
      :blocking_dependencies, :blocked_dependencies, :comments
    )
    # Only the board overlay draws links, so only it pays for loading them.
    base_issues = base_issues.includes(:outgoing_links) if dependency_overlay?

    @display_service = IssueDisplayService.new(
      base_issues, @display_options.merge(search_query: params[:q]), current_team
    )
    @grouped_issues = @display_service.grouped_issues
    @empty_groups = @display_service.empty_groups
    load_index_filters
    @thread_counts = HourglassThreadCountService.call(
      issues: @grouped_issues.values.flat_map { |group| group[:issues] }, user: Current.user
    )
  end

  def show
    Current.user.notifications.unread.where(issue_id: @issue.id).update_all(read_at: Time.current)
    load_form_collections
    @issue_thread_link = HourglassLink.for_issue(@issue).first
    HourglassLinkReadState.touch_for(user: Current.user, hourglass_link: @issue_thread_link) if @issue_thread_link
  end

  def new
    @team = current_team
    prefill = params.slice(:lane_id, :project_id).permit(:lane_id, :project_id).compact_blank
    @issue = current_team.issues.new(prefill.merge(assignee: Current.user))
    @issue.nest_under(params[:parent_issue_id], eligible_projects: Current.user.eligible_projects)
    @return_to = navigation_return_path
    load_form_collections
  end

  def create
    @issue = current_team.issues.new(issue_params)
    @issue.creator = Current.user
    load_form_collections

    if create_references_valid? && @issue.save
      track_issue_created
      detect_issue_references
      notify_mentions_on(@issue, text: @issue.description)
      HourglassOutboundEmitterJob.dispatch_create(@issue, Current.user)
      NotificationService.notify_assigned(issue: @issue, actor: Current.user)
      NotificationService.notify_issue_created(issue: @issue, actor: Current.user)
      redirect_after_create
    else
      render_invalid_new
    end
  end

  # A turbo_stream request (the form's team switch) answers with the chosen team's form fields.
  def edit
    load_form_collections
  end

  def update
    load_form_collections
    return render_invalid_references if issue_params_refused? || !form_references_valid?(@issue, issue_params)

    if move_and_save?
      attach_new_files(@issue, issue_params[:files])
      after_successful_update

      respond_to do |format|
        format.turbo_stream { render(:update) }
        format.html { redirect_to after_update_path, notice: 'Issue was successfully updated.' }
      end
    else
      render_invalid_form(:edit)
    end
  end

  def destroy
    project_id = @issue.project_id
    @issue.destroy
    track_issue_deleted(@issue) if @issue.destroyed?
    ProjectVelocityJob.perform_later(project_id) if project_id.present?
    redirect_to navigation_return_path(leaving: team_issue_path(@issue.team, @issue)) || team_issues_path(@issue.team),
                notice: 'Issue was successfully deleted.'
  end

  def card
    render partial: 'issues/hover_card', locals: { issue: @issue }, layout: false
  end

  def search
    render json: search_issues.limit(20).map { |issue|
      { id: issue.id, identifier: issue.identifier, title: issue.title }
    }
  end

  private

  def assign_update_attributes
    @issue.assign_attributes_touching_labels(issue_params.except(:files))
    @issue.apply_lane_timestamps!
    IssueAssigneeDrop.call(@issue)
  end

  def search_issues
    issues = current_team.issues.not_archived.includes(:lane)
    issues = issues.where.not(id: params[:exclude_id]) if params[:exclude_id].present?
    issues.matching_search(params[:q])
  end

  def set_issue
    @issue = current_team.reachable_issues
                         .with_links.includes(:team, :lane, :project, :labels, :assignee, :creator,
                                              :sub_issues, comments: :user).find(params[:id])
  rescue ActiveRecord::RecordNotFound
    redirect_to root_path, alert: 'Issue not found.'
  end

  def authorize_issue_modification!
    # Allow any team member to update issues for inline editing
    return if current_team.users.include?(Current.user)

    # Only allow creator or team admin for edit/destroy actions
    return if (@issue.creator == Current.user || team_admin?(@issue.team)) && action_name.in?(%w[edit destroy])

    redirect_to team_issue_path(@issue.team, @issue), alert: 'You do not have permission to modify this issue.'
  end

  def render_invalid_references
    render_invalid_form(:edit)
  end

  def redirect_after_create
    return_to = navigation_return_path
    if params[:create_more] == '1'
      redirect_to new_team_issue_path(@issue.team, return_to: return_to, parent_issue_id: @issue.parent_issue_id),
                  notice: 'Issue was successfully created. Create another?'
    else
      redirect_to return_to || team_issues_path(@issue.team), notice: 'Issue was successfully created.'
    end
  end

  def after_successful_update
    track_issue_updated
    @issue.enqueue_velocity_recalculation!
    @latest_version = @issue.versions.last
    notify_mentions_on(@issue, text: @issue.description, previous_text: @issue.description_previously_was)
    enqueue_after_update_job
  end

  def enqueue_after_update_job
    IssueAfterUpdateJob.perform_later(
      issue_id: @issue.id, user_id: Current.user.id,
      description_changed: @issue.saved_change_to_description?, version_id: @latest_version&.id
    )
  end

  def detect_issue_references
    IssueReferenceService.call(source_issue: @issue, text: @issue.description,
                               source_type: 'description', user: Current.user)
  end

  def issue_params
    params.require(:issue).permit(
      :title, :description, :lane_id, :priority, :estimate, :due_date, :assignee_id, :project_id,
      :parent_issue_id, label_ids: [], files: []
    )
  end
end
