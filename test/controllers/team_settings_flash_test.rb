require 'test_helper'

# Saving team settings redirects back to the settings page, which must show the flash so the
# admin can tell the save worked (JAIT-338).
class TeamSettingsFlashTest < ActionDispatch::IntegrationTest
  setup do
    @admin = User.create!(name: 'Admin', email: "admin-#{SecureRandom.hex(4)}@example.com", password: 'password')
    @team = Workspace.create!(name: 'Acme', owner: @admin).teams.create!(name: 'Engineering', identifier: 'TSF')
    @team.team_memberships.create!(user: @admin, role: :admin)
    @team.lanes.create!(name: 'Backlog', position: 0)
    sign_in_as(@admin)
  end

  test 'saving team details shows a confirmation' do
    patch team_path(@team), params: { team: { name: 'Platform', identifier: 'TSF' } }
    assert_redirected_to edit_team_path(@team)

    follow_redirect!

    assert_response :success
    assert_select '[data-controller="flash"]', text: /Team updated successfully/
  end

  test 'an alert from a lanes action is shown on the settings page' do
    only_lane = @team.lanes.first
    @team.lanes.where.not(id: only_lane.id).destroy_all

    delete team_lane_path(@team, only_lane)
    follow_redirect!

    assert_response :success
    assert_select '[data-controller="flash"]', text: /Cannot delete the last lane/
  end
end
