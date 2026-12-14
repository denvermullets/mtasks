require 'test_helper'

class IssueAttachmentsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = User.create!(name: 'Test User', email: 'issue_attachments@example.com', password: 'password')
    @workspace = Workspace.create!(name: 'Test Workspace', owner: @user)
    @team = @workspace.teams.create!(name: 'Test Team', identifier: 'TST')
    @team.team_memberships.create!(user: @user)
    lane = @team.lanes.create!(name: 'Backlog', position: 0)
    @issue = @team.issues.create!(title: 'Test issue', lane: lane, creator: @user)
    @issue.files.attach(io: StringIO.new('old'), filename: 'old.png', content_type: 'image/png')
    @issue.files.attach(io: StringIO.new('keep'), filename: 'keep.txt', content_type: 'text/plain')

    sign_in_as(@user)
  end

  test 'destroy removes only the chosen attachment and returns to the edit page' do
    old = @issue.files_attachments.joins(:blob).find_by(active_storage_blobs: { filename: 'old.png' })

    delete team_issue_attachment_path(@team, @issue, old)

    assert_redirected_to edit_team_issue_path(@team, @issue)
    assert_equal(['keep.txt'], @issue.reload.files.map { |f| f.filename.to_s })
  end

  test 'destroy touches the issue so updated_since pulls see the change' do
    @issue.update_column(:updated_at, 1.day.ago)

    delete team_issue_attachment_path(@team, @issue, @issue.files_attachments.first)

    assert_operator @issue.reload.updated_at, :>, 1.minute.ago
  end

  test 'destroy ignores an attachment that belongs to another issue' do
    other = @team.issues.create!(title: 'Other', lane: @issue.lane, creator: @user)
    other.files.attach(io: StringIO.new('x'), filename: 'other.txt', content_type: 'text/plain')

    delete team_issue_attachment_path(@team, @issue, other.files_attachments.first)

    assert_redirected_to edit_team_issue_path(@team, @issue)
    assert other.reload.files.attached?
    assert_equal 2, @issue.reload.files.count
  end

  test 'edit page shows a remove control for each attachment' do
    get edit_team_issue_path(@team, @issue)

    @issue.files_attachments.each do |attachment|
      assert_select "form#remove_attachment_#{attachment.id}[action=?]",
                    team_issue_attachment_path(@team, @issue, attachment)
      assert_select "button[form=remove_attachment_#{attachment.id}]", text: 'Remove'
    end
  end
end
