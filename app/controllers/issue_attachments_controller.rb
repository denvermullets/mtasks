# Removes a file from an issue in the web UI, so an outdated attachment (a revised mockup, say) can
# be swapped for its replacement. The API's counterpart is Api::V1::AttachmentsController#destroy.
class IssueAttachmentsController < ApplicationController
  before_action :require_team!
  before_action :set_issue

  def destroy
    attachment = @issue.files_attachments.find_by(id: params[:id])
    return redirect_to(edit_team_issue_path(current_team, @issue), alert: 'File not found.') unless attachment

    attachment.purge
    @issue.touch
    track_feature('issue-attachment', 'remove', entity: 'issue', count: 1)
    redirect_to edit_team_issue_path(current_team, @issue), notice: 'File removed.'
  end

  private

  def set_issue
    @issue = current_team.reachable_issues.find(params[:issue_id])
  rescue ActiveRecord::RecordNotFound
    redirect_to root_path, alert: 'Issue not found.'
  end
end
