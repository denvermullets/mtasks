require 'test_helper'

class ProjectsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = User.create!(name: 'Test User', email: 'proj_ctrl@example.com', password: 'password')
    @workspace = Workspace.create!(name: 'Test Workspace', owner: @user)
    @team = @workspace.teams.create!(name: 'Test Team', identifier: 'PCT')
    @team.team_memberships.create!(user: @user)

    @project = @team.projects.create!(name: 'Test Project', description: 'A project', status: 'backlog')

    sign_in_as(@user)
  end

  test 'index lists projects' do
    get team_projects_path(@team)
    assert_response :success
    assert_includes response.body, 'Test Project'
  end

  test 'index hides completed projects by default' do
    completed = @team.projects.create!(name: 'Wrapped', status: 'completed')

    get team_projects_path(@team)
    assert_response :success
    assert_not_includes response.body, completed.name
  end

  test 'index shows completed projects when hide_completed=0' do
    completed = @team.projects.create!(name: 'Wrapped', status: 'completed')

    get team_projects_path(@team, hide_completed: '0')
    assert_response :success
    assert_includes response.body, completed.name
  end

  test 'card renders a hover-card fragment for the project' do
    get card_team_project_path(@team, @project)
    assert_response :success
    assert_includes response.body, 'Test Project'
    assert_includes response.body, 'Progress'
  end

  test 'show displays project' do
    get team_project_path(@team, @project)
    assert_response :success
    assert_includes response.body, 'Test Project'
  end

  test 'new renders form' do
    get new_team_project_path(@team)
    assert_response :success
  end

  test 'creates project' do
    assert_difference 'Project.count', 1 do
      post team_projects_path(@team),
           params: { project: { name: 'New Project', status: 'backlog', priority: 'medium' } }
    end

    assert_redirected_to team_project_path(@team, Project.last)
  end

  test 'create with invalid params renders errors' do
    assert_no_difference 'Project.count' do
      post team_projects_path(@team), params: { project: { name: '' } }
    end

    assert_response :unprocessable_entity
  end

  test 'edit renders form' do
    get edit_team_project_path(@team, @project)
    assert_response :success
  end

  test 'edit gives every attachment a Remove button whose form sits outside the project form' do
    @project.files.attach(io: StringIO.new('a'), filename: 'a.txt', content_type: 'text/plain')
    @project.files.attach(io: StringIO.new('b'), filename: 'b.txt', content_type: 'text/plain')

    get edit_team_project_path(@team, @project)

    assert_select "form[action='#{team_project_path(@team, @project)}'] form", count: 0
    @project.files.each do |file|
      assert_select "form#remove_project_file_#{file.id}[action=?]",
                    purge_file_team_project_path(@team, @project, file_id: file.id)
      assert_select "button[form=remove_project_file_#{file.id}]", text: 'Remove'
    end
  end

  test 'purge_file removes only the chosen attachment' do
    @project.files.attach(io: StringIO.new('a'), filename: 'a.txt', content_type: 'text/plain')
    @project.files.attach(io: StringIO.new('b'), filename: 'b.txt', content_type: 'text/plain')
    first = @project.files.find { |f| f.filename.to_s == 'a.txt' }

    delete purge_file_team_project_path(@team, @project, file_id: first.id)

    assert_redirected_to edit_team_project_path(@team, @project)
    assert_equal(['b.txt'], @project.reload.files.map { |f| f.filename.to_s })
  end

  test 'updates project' do
    patch team_project_path(@team, @project),
          params: { project: { name: 'Updated', status: 'started' } }

    assert_redirected_to team_project_path(@team, @project)
    @project.reload
    assert_equal 'Updated', @project.name
    assert_equal 'started', @project.status
  end

  test 'destroys project' do
    assert_difference 'Project.count', -1 do
      delete team_project_path(@team, @project)
    end

    assert_redirected_to team_projects_path(@team)
  end

  test 'show displays project issues' do
    lane = @team.lanes.create!(name: 'Backlog', position: 0)
    @team.issues.create!(title: 'Project Issue', lane: lane, creator: @user, project: @project)
    @team.issues.create!(title: 'Done Issue', lane: lane, creator: @user, project: @project, completed_at: Time.current)

    # Defaults to the 'active' filter, which hides completed issues.
    get team_project_path(@team, @project)
    assert_response :success
    assert_includes response.body, 'Project Issue'
    assert_not_includes response.body, 'Done Issue'

    get team_project_path(@team, @project, filter: 'all')
    assert_includes response.body, 'Project Issue'
    assert_includes response.body, 'Done Issue'
  end

  test 'update sets roadmap_commitment and responds with turbo_stream' do
    patch team_project_path(@team, @project),
          params: { project: { roadmap_commitment: 'now' } },
          headers: { 'Accept' => 'text/vnd.turbo-stream.html' }

    assert_response :success
    assert_equal 'now', @project.reload.roadmap_commitment
    assert_match(/turbo-stream/, @response.content_type)
  end

  test 'sidebar date change also refreshes the progress chart' do
    lane = @team.lanes.create!(name: 'Backlog', position: 0)
    @team.issues.create!(title: 'Chart Issue', lane: lane, creator: @user, project: @project, created_at: 5.days.ago)
    @project.update_columns(total_issues_count: 1) # normally cached by ProjectVelocityJob

    patch team_project_path(@team, @project),
          params: { project: { start_date: 5.days.ago.to_date, due_date: 10.days.from_now.to_date } },
          headers: { 'Accept' => 'text/vnd.turbo-stream.html, text/html', 'Turbo-Frame' => 'project_sidebar' }

    assert_response :success
    assert_select 'turbo-stream[action=replace][target=project_sidebar]'
    assert_select "turbo-stream[action=replace][target=project_progress_chart_#{@project.id}]" do
      expected = @project.reload.expected_progress_line
      assert_not_empty expected
      assert_select '[data-progress-chart-expected-value=?]', expected.to_json
    end
  end

  test 'update clears roadmap_commitment when blank' do
    @project.update!(roadmap_commitment: 'next')

    patch team_project_path(@team, @project),
          params: { project: { roadmap_commitment: '' } },
          headers: { 'Accept' => 'text/vnd.turbo-stream.html' }

    assert_response :success
    assert_nil @project.reload.roadmap_commitment
  end

  test 'show renders the four-tab nav' do
    get team_project_path(@team, @project)
    assert_response :success
    assert_includes response.body, 'Overview'
    assert_includes response.body, 'Issues'
    assert_includes response.body, 'Discussion'
    assert_includes response.body, 'Activity'
  end

  test 'discussion renders unlinked empty state' do
    get discussion_team_project_path(@team, @project)
    assert_response :success
    assert_includes response.body, 'No channel linked yet'
    assert_includes response.body, 'Link a Hourglass channel'
  end

  test 'discussion renders linked state when link is present' do
    link_project_to_channel('C123', 'general')

    get discussion_team_project_path(@team, @project)
    assert_response :success
    assert_includes response.body, 'general'
    assert_includes response.body, 'No messages yet'
  end

  test 'discussion with ?thread= filters to that thread and shows back link' do
    link_project_to_channel('C123', 'general')
    HourglassMessageCache.create!(hourglass_message_id: 'in_thread', hourglass_channel_id: 'C123',
                                  hourglass_thread_id: 'T_root', body: 'thread body',
                                  posted_at: 1.minute.ago, source: 'webhook')
    HourglassMessageCache.create!(hourglass_message_id: 'channel_only', hourglass_channel_id: 'C123',
                                  body: 'channel body', posted_at: 30.seconds.ago, source: 'webhook')

    get discussion_team_project_path(@team, @project, thread: 'T_root')

    assert_response :success
    assert_includes response.body, 'thread body'
    assert_not_includes response.body, 'channel body'
    assert_includes response.body, 'back to'
  end

  test 'activity renders placeholder' do
    get activity_team_project_path(@team, @project)
    assert_response :success
    assert_includes response.body, 'Activity feed coming soon'
  end

  test 'overview renders description' do
    get overview_team_project_path(@team, @project)
    assert_response :success
    assert_includes response.body, 'A project'
  end

  private

  def link_project_to_channel(channel_id, channel_name)
    integration = @workspace.hourglass_integrations.create!(
      hourglass_server_id: 'srv', base_url: 'https://hg.test', api_token: 'tok',
      webhook_secret: 'wh', connected_by_user: @user
    )
    @project.create_hourglass_channel_link!(
      link_type: 'project_channel', team: @team,
      hourglass_channel_id: channel_id, hourglass_channel_name: channel_name,
      hourglass_integration: integration, created_by_user: @user
    )
  end
end
