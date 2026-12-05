require 'test_helper'

class ProjectsHelperTest < ActionView::TestCase
  setup do
    user = User.create!(name: 'U', email: 'ph_label@example.com', password: 'password')
    workspace = Workspace.create!(name: 'W', owner: user)
    @home = workspace.teams.create!(name: 'Home', identifier: 'HOM')
    @other = workspace.teams.create!(name: 'Other', identifier: 'OTH')
  end

  test 'home-team project label is just the name' do
    project = @home.projects.create!(name: 'Alpha', status: 'backlog')
    assert_equal 'Alpha', project_label(project, @home)
  end

  test 'cross-team project label is KEY · Name' do
    project = @other.projects.create!(name: 'Beta', status: 'backlog')
    assert_equal 'OTH · Beta', project_label(project, @home)
  end

  test 'nil project yields nil' do
    assert_nil project_label(nil, @home)
  end
end
