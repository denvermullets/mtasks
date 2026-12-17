require 'test_helper'

# The team settings page is admin-only, so the sidebar team menu offers its link only to admins.
class SidebarTeamSettingsLinkTest < ActionDispatch::IntegrationTest
  setup do
    @owner = User.create!(name: 'Owner', email: "owner-#{SecureRandom.hex(4)}@example.com", password: 'password')
    @admin = User.create!(name: 'Admin', email: "admin-#{SecureRandom.hex(4)}@example.com", password: 'password')
    @member = User.create!(name: 'Member', email: "member-#{SecureRandom.hex(4)}@example.com",
                           password: 'password')
    @team = Workspace.create!(name: 'Acme', owner: @owner).teams.create!(name: 'Engineering', identifier: 'STS')
    @team.team_memberships.create!(user: @owner, role: :admin)
    @team.team_memberships.create!(user: @admin, role: :admin)
    @team.team_memberships.create!(user: @member, role: :member)
    @team.lanes.create!(name: 'Backlog', position: 0)
  end

  test 'a plain member does not see the team settings link' do
    sign_in_as(@member)
    get team_issues_path(@team)

    assert_response :success
    assert_select "a[href='#{edit_team_path(@team)}']", count: 0
  end

  test 'an admin sees the team settings link' do
    sign_in_as(@admin)
    get team_issues_path(@team)

    assert_response :success
    assert_select "a[href='#{edit_team_path(@team)}']"
  end

  test 'the owner sees the team settings link' do
    sign_in_as(@owner)
    get team_issues_path(@team)

    assert_response :success
    assert_select "a[href='#{edit_team_path(@team)}']"
  end
end
