require 'test_helper'

# Carol is on team A (home) and team B. Alice is only on A. The shared project picker offers
# "Other teams ›" only to Carol, and lists B's projects (any status) behind it.
class ProjectPickerDrillInTest < ActionDispatch::IntegrationTest
  setup do
    @alice = User.create!(name: 'Alice', email: 'pd_alice@example.com', password: 'password')
    @carol = User.create!(name: 'Carol', email: 'pd_carol@example.com', password: 'password')
    @team_a = Workspace.create!(name: 'PD WS A', owner: @alice).teams.create!(name: 'Team A', identifier: 'PDA')
    @team_b = Workspace.create!(name: 'PD WS B', owner: @carol).teams.create!(name: 'Team B', identifier: 'PDB')
    [@alice, @carol].each { |u| @team_a.team_memberships.create!(user: u) }
    @team_b.team_memberships.create!(user: @carol)
    @lane = @team_a.lanes.create!(name: 'Backlog', position: 0)
    @team_b.lanes.create!(name: 'Backlog', position: 0)
    @a_project = @team_a.projects.create!(name: 'Alpha work')
    @b_project = @team_b.projects.create!(name: 'Beta work')
    @b_done = @team_b.projects.create!(name: 'Beta done', status: :completed)
    @issue = @team_a.issues.create!(title: 'Home issue', lane: @lane, creator: @alice)
  end

  def visit_surface(name)
    case name
    when :form then get new_team_issue_path(@team_a)
    when :sidebar then get team_issue_path(@team_a, @issue)
    when :card then get team_issues_path(@team_a)
    end
    assert_response :success, name
  end

  SURFACES = %i[form sidebar card].freeze

  test 'Carol sees Other teams and the teams projects of every status in all three pickers' do
    sign_in_as(@carol)
    SURFACES.each do |name|
      visit_surface(name)
      assert_select '[data-project-level=root] button[data-project-levels-open=teams]', { minimum: 1 }, name.to_s
      assert_select "[data-project-level=teams] button[data-project-levels-open=team-#{@team_b.id}]", { minimum: 1 },
                    name.to_s
      assert_select "[data-project-level=team-#{@team_b.id}] .project-option[data-project-id='#{@b_project.id}']",
                    { minimum: 1 }, name.to_s
      assert_select "[data-project-level=team-#{@team_b.id}] .project-option[data-project-id='#{@b_done.id}']",
                    { minimum: 1 }, name.to_s
      assert_select "[data-project-level=team-#{@team_b.id}] .project-option[data-project-name='PDB · Beta work']",
                    { minimum: 1 }, name.to_s
      assert_select '[data-project-level=teams] button[data-project-levels-open=root]', { minimum: 1 }, name.to_s
    end
  end

  test 'drill-in rows and back buttons use cursor-pointer' do
    sign_in_as(@carol)
    visit_surface(:form)
    assert_select '[data-project-level] button:not(.cursor-pointer)', 0
  end

  test 'Alice sees no Other teams' do
    sign_in_as(@alice)
    SURFACES.each do |name|
      visit_surface(name)
      assert_select '[data-project-level=teams]', 0, name.to_s
      assert_no_match(/Other teams/, response.body, name.to_s)
    end
  end

  test 'no Other teams when the other team has no projects' do
    @b_project.destroy!
    @b_done.destroy!
    sign_in_as(@carol)
    visit_surface(:form)
    assert_no_match(/Other teams/, response.body)
  end

  test 'an archived other team is not offered' do
    @team_b.update_columns(archived_at: Time.current)
    sign_in_as(@carol)
    visit_surface(:form)
    assert_no_match(/Other teams/, response.body)
  end

  test 'a current project on another team is pinned checked at the first level' do
    @issue.update_columns(project_id: @b_project.id)
    sign_in_as(@carol)
    visit_surface(:sidebar)
    assert_select "[data-project-level=root] [data-project-pinned] .project-option[data-project-id='#{@b_project.id}']",
                  minimum: 1 do
      assert_select '[data-project-check]:not(.invisible)', minimum: 1
    end
  end

  test 'New Project creates on the home team' do
    sign_in_as(@carol)
    visit_surface(:form)
    assert_select "a[href='#{new_team_project_path(@team_a)}']", text: /New Project/
    assert_select "a[href='#{new_team_project_path(@team_b)}']", 0
  end
end
