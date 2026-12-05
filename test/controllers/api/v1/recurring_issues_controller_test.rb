require 'test_helper'

module Api
  module V1
    class RecurringIssuesControllerTest < ActionDispatch::IntegrationTest
      setup do
        @user = User.create!(name: 'API User', email: 'api_recurring@example.com', password: 'password')
        @workspace = Workspace.create!(name: 'API Workspace', owner: @user)
        @team = @workspace.teams.create!(name: 'API Team', identifier: 'ARC')
        @team.team_memberships.create!(user: @user)
        @headers = api_headers_for(@user)

        @recurring = create_recurring(@team, title: 'Deploy', frequency: :weekly, weekday: 3)
      end

      test 'lists recurring issues with schedule fields and summary' do
        get api_v1_team_recurring_issues_path(@team), headers: @headers

        assert_response :success
        assert response.headers['X-Server-Time'].present?
        json = JSON.parse(response.body)
        assert_equal 1, json.length
        row = json.first
        assert_equal 'Deploy', row['title']
        assert_equal 'weekly', row['frequency']
        assert_equal 3, row['weekday']
        assert_equal 'Every week on Wednesday', row['schedule_summary']
        assert_equal @user.id, row['creator']['id']
        assert_equal [], row['label_ids']
        assert_equal true, row['active']
      end

      test 'updated_since filters' do
        old = create_recurring(@team, title: 'Old')
        old.update_columns(updated_at: 2.days.ago)

        get api_v1_team_recurring_issues_path(@team), params: { updated_since: 1.day.ago.iso8601 }, headers: @headers

        assert_equal ['Deploy'], JSON.parse(response.body).pluck('title')
      end

      test 'never lists another team recurring issues' do
        other = @workspace.teams.create!(name: 'Other', identifier: 'OTH')
        other.team_memberships.create!(user: @user)
        create_recurring(other, title: 'Elsewhere')

        get api_v1_team_recurring_issues_path(@team), headers: @headers

        assert_equal ['Deploy'], JSON.parse(response.body).pluck('title')
      end

      test 'team outside the token is 404' do
        stranger = User.create!(name: 'S', email: 'stranger_rec@example.com', password: 'password')
        ws = Workspace.create!(name: 'Other WS', owner: stranger)
        foreign = ws.teams.create!(name: 'Foreign', identifier: 'FRN')
        foreign.team_memberships.create!(user: stranger)

        get api_v1_team_recurring_issues_path(foreign), headers: @headers

        assert_response :not_found
      end

      test 'create returns 201 with schedule summary and computed next run' do
        post api_v1_team_recurring_issues_path(@team), params: create_body(frequency: 'weekly', weekday: 1,
                                                                           starts_on: '2030-01-01'), headers: @headers

        assert_response :created
        json = JSON.parse(response.body)
        assert_equal 'Every week on Monday', json['schedule_summary']
        assert_equal '2030-01-07', json['next_run_on']
        assert_equal @user.id, json['creator']['id']
        assert_equal 1, @team.recurring_issues.where(title: 'Standup').count
      end

      test 'create defaults time zone to the user time zone' do
        post api_v1_team_recurring_issues_path(@team), params: create_body, headers: @headers

        assert_response :created
        assert_equal @user.time_zone, JSON.parse(response.body)['time_zone']
      end

      test 'create honours an explicit time zone and label ids' do
        label = @team.labels.create!(name: 'ops', color: '#ff0000')
        post api_v1_team_recurring_issues_path(@team),
             params: create_body(time_zone: 'Tokyo', label_ids: [label.id]), headers: @headers

        assert_response :created
        json = JSON.parse(response.body)
        assert_equal 'Tokyo', json['time_zone']
        assert_equal [label.id], json['label_ids']
      end

      test 'a member of A and B can save a template on A targeting a B project' do
        team_b = @workspace.teams.create!(name: 'Team B', identifier: 'TMB')
        team_b.team_memberships.create!(user: @user)
        project_b = team_b.projects.create!(name: 'B project')

        post api_v1_team_recurring_issues_path(@team), params: create_body(project_id: project_b.id), headers: @headers
        assert_response :created
        assert_equal project_b.id, RecurringIssue.find(JSON.parse(response.body)['id']).project_id

        patch api_v1_team_recurring_issue_path(@team, @recurring),
              params: { recurring_issue: { project_id: project_b.id } }.to_json, headers: @headers
        assert_response :success
        assert_equal project_b.id, @recurring.reload.project_id
      end

      test 'a member of A only gets the shared 422 for a B project' do
        team_b = @workspace.teams.create!(name: 'Team B', identifier: 'TMB')
        project_b = team_b.projects.create!(name: 'B project')

        assert_no_difference 'RecurringIssue.count' do
          post api_v1_team_recurring_issues_path(@team), params: create_body(project_id: project_b.id),
                                                         headers: @headers
        end
        assert_response :unprocessable_entity
        assert_includes JSON.parse(response.body)['errors'], 'project_id is not a project you can use'
      end

      test 'create rejects references from another team' do
        other = @workspace.teams.create!(name: 'Other', identifier: 'OTH')
        other.team_memberships.create!(user: @user)
        stranger = @workspace.teams.create!(name: 'Stranger', identifier: 'STR')
        foreign = {
          lane_id: other.lanes.first&.id || other.lanes.create!(name: 'L', position: 1).id,
          project_id: stranger.projects.create!(name: 'P').id,
          assignee_id: User.create!(name: 'X', email: 'x_rec@example.com', password: 'password').id,
          label_ids: [other.labels.create!(name: 'l', color: '#000000').id]
        }
        foreign.each do |key, value|
          assert_no_difference 'RecurringIssue.count' do
            post api_v1_team_recurring_issues_path(@team), params: create_body(key => value), headers: @headers
          end
          assert_response :unprocessable_entity, key.to_s
        end
      end

      test 'create with invalid schedule is 422' do
        post api_v1_team_recurring_issues_path(@team), params: create_body(interval: 0), headers: @headers
        assert_response :unprocessable_entity

        post api_v1_team_recurring_issues_path(@team), params: create_body(starts_on: 'nope'), headers: @headers
        assert_response :unprocessable_entity
      end

      test 'create with a read-only token is 403' do
        token = ApiToken.generate_for(@user, name: 'RO', scopes: %w[read])
        headers = { 'Authorization' => "Bearer #{token.raw_token}", 'Content-Type' => 'application/json' }
        post api_v1_team_recurring_issues_path(@team), params: create_body, headers: headers
        assert_response :forbidden
      end

      test 'toggling active leaves next_run_on unchanged' do
        @recurring.update_columns(next_run_on: Date.new(2031, 5, 5))

        patch api_v1_team_recurring_issue_path(@team, @recurring),
              params: { recurring_issue: { active: false } }.to_json, headers: @headers

        assert_response :success
        json = JSON.parse(response.body)
        assert_equal false, json['active']
        assert_equal '2031-05-05', json['next_run_on']
        assert_equal Date.new(2031, 5, 5), @recurring.reload.next_run_on
      end

      test 'update with starts_on recalculates next_run_on' do
        patch api_v1_team_recurring_issue_path(@team, @recurring),
              params: { recurring_issue: { weekday: 1, starts_on: '2030-01-01' } }.to_json, headers: @headers

        assert_response :success
        assert_equal '2030-01-07', JSON.parse(response.body)['next_run_on']
      end

      test 'update with invalid values is 422' do
        patch api_v1_team_recurring_issue_path(@team, @recurring),
              params: { recurring_issue: { interval: 0 } }.to_json, headers: @headers

        assert_response :unprocessable_entity
      end

      test 'update rejects references from another team' do
        other = @workspace.teams.create!(name: 'Other', identifier: 'OTH')

        patch api_v1_team_recurring_issue_path(@team, @recurring),
              params: { recurring_issue: { project_id: other.projects.create!(name: 'P').id } }.to_json,
              headers: @headers

        assert_response :unprocessable_entity
        assert_nil @recurring.reload.project_id
      end

      test 'update of a recurring issue from another team is 404' do
        other = @workspace.teams.create!(name: 'Other', identifier: 'OTH')
        other.team_memberships.create!(user: @user)
        theirs = create_recurring(other, title: 'Theirs')

        patch api_v1_team_recurring_issue_path(@team, theirs),
              params: { recurring_issue: { title: 'Hijacked' } }.to_json, headers: @headers

        assert_response :not_found
        assert_equal 'Theirs', theirs.reload.title
      end

      test 'destroy returns 204, keeps spawned issues and appears in the deleted feed' do
        lane = @team.lanes.create!(name: 'Backlog', position: 0)
        issue = @team.issues.create!(title: 'Spawned', lane: lane, creator: @user, recurring_issue: @recurring)
        id = @recurring.id

        delete api_v1_team_recurring_issue_path(@team, @recurring), headers: @headers

        assert_response :no_content
        assert_nil RecurringIssue.find_by(id: id)
        assert_nil issue.reload.recurring_issue_id

        get api_v1_team_deleted_path(@team), headers: @headers
        entries = JSON.parse(response.body).map { |e| e.slice('record_type', 'record_id') }
        assert_includes entries, { 'record_type' => 'RecurringIssue', 'record_id' => id }
      end

      test 'update and destroy with a read-only token are 403' do
        token = ApiToken.generate_for(@user, name: 'RO', scopes: %w[read])
        headers = { 'Authorization' => "Bearer #{token.raw_token}", 'Content-Type' => 'application/json' }

        patch api_v1_team_recurring_issue_path(@team, @recurring),
              params: { recurring_issue: { active: false } }.to_json, headers: headers
        assert_response :forbidden

        delete api_v1_team_recurring_issue_path(@team, @recurring), headers: headers
        assert_response :forbidden
        assert RecurringIssue.exists?(@recurring.id)
      end

      test 'update and destroy for a team outside the token are 404' do
        stranger = User.create!(name: 'S', email: 'stranger_rec2@example.com', password: 'password')
        ws = Workspace.create!(name: 'Other WS', owner: stranger)
        foreign = ws.teams.create!(name: 'Foreign', identifier: 'FRN')
        foreign.team_memberships.create!(user: stranger)
        theirs = create_recurring(foreign, title: 'Theirs')

        patch api_v1_team_recurring_issue_path(foreign, theirs),
              params: { recurring_issue: { active: false } }.to_json, headers: @headers
        assert_response :not_found

        delete api_v1_team_recurring_issue_path(foreign, theirs), headers: @headers
        assert_response :not_found
      end

      private

      def create_body(starts_on: '2030-01-01', **attrs)
        { recurring_issue: { title: 'Standup', frequency: 'daily', interval: 1, starts_on: starts_on }.merge(attrs) }
          .to_json
      end

      def create_recurring(team, **attrs)
        RecurringIssue.create!({ team: team, creator: @user, title: 'R', frequency: :daily,
                                 next_run_on: Date.current }.merge(attrs))
      end
    end
  end
end
