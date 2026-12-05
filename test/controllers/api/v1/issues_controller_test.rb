require 'test_helper'

module Api
  module V1
    class IssuesControllerTest < ActionDispatch::IntegrationTest
      setup do
        setup_cross_team_api
        @user = User.create!(name: 'API User', email: 'api_issues@example.com', password: 'password')
        @workspace = Workspace.create!(name: 'API Workspace', owner: @user)
        @team = @workspace.teams.create!(name: 'API Team', identifier: 'APT')
        @team.team_memberships.create!(user: @user)

        @backlog = @team.lanes.create!(name: 'Backlog', position: 0)
        @done = @team.lanes.create!(name: 'Done', position: 1, category: 'completed')

        @issue = @team.issues.create!(title: 'Existing issue', lane: @backlog, creator: @user)
        @headers = api_headers_for(@user)
      end

      # Authentication
      test 'returns unauthorized without token' do
        get api_v1_team_issues_path(@team), headers: { 'Content-Type' => 'application/json' }
        assert_response :unauthorized
      end

      # Team scoping
      test 'returns not found for non-member team' do
        other_user = User.create!(name: 'Other', email: 'other_issues@example.com', password: 'password')
        other_workspace = Workspace.create!(name: 'Other WS', owner: other_user)
        other_team = other_workspace.teams.create!(name: 'Other', identifier: 'OTR')

        get api_v1_team_issues_path(other_team), headers: @headers
        assert_response :not_found
      end

      # Sync fields
      test 'issue JSON includes team_id, team_number, archived_at and recurring_issue_id' do
        recurring = @team.recurring_issues.create!(title: 'Weekly', frequency: 'weekly', weekday: 1, interval: 1,
                                                   next_run_on: Date.current, time_zone: 'UTC', creator: @user)
        spawned = @team.issues.create!(title: 'Spawned', lane: @backlog, creator: @user, recurring_issue: recurring)
        archived = @team.issues.create!(title: 'Old', lane: @backlog, creator: @user)
        archived.update_columns(archived_at: Time.current)

        get api_v1_team_issues_path(@team), headers: @headers
        rows = JSON.parse(response.body).index_by { |i| i['id'] }
        assert_equal @team.id, rows[@issue.id]['team_id']
        assert_equal @issue.team_number, rows[@issue.id]['team_number']
        assert_nil rows[@issue.id]['archived_at']
        assert_nil rows[@issue.id]['recurring_issue_id']
        assert_equal recurring.id, rows[spawned.id]['recurring_issue_id']

        get api_v1_team_issue_path(@team, archived), headers: @headers
        assert_response :success
        assert_not_nil JSON.parse(response.body)['archived_at']
      end

      # Index: incremental pull
      test 'index sends X-Server-Time' do
        get api_v1_team_issues_path(@team), headers: @headers

        assert_response :success
        assert Time.iso8601(response.headers['X-Server-Time'])
      end

      test 'updated_since returns issues at or after the time, oldest first, ties by id' do
        t = Time.utc(2026, 1, 1, 12)
        old = @team.issues.create!(title: 'Old', lane: @backlog, creator: @user)
        a = @team.issues.create!(title: 'A', lane: @backlog, creator: @user)
        b = @team.issues.create!(title: 'B', lane: @backlog, creator: @user)
        c = @team.issues.create!(title: 'C', lane: @backlog, creator: @user)
        @issue.update_columns(updated_at: t - 1.day)
        old.update_columns(updated_at: t - 1.second)
        c.update_columns(updated_at: t + 1.minute)
        a.update_columns(updated_at: t)
        b.update_columns(updated_at: t)

        get api_v1_team_issues_path(@team), params: { updated_since: t.iso8601 }, headers: @headers

        assert_response :success
        assert_equal [a.id, b.id, c.id], JSON.parse(response.body).pluck('id')
        assert response.headers['X-Server-Time'].present?
      end

      test 'archived issues are excluded by default and included with include_archived=1' do
        t = Time.utc(2026, 1, 1, 12)
        @issue.update_columns(updated_at: t - 1.day)
        archived = @team.issues.create!(title: 'Archived', lane: @backlog, creator: @user)
        archived.archive!

        get api_v1_team_issues_path(@team), params: { updated_since: t.iso8601 }, headers: @headers
        assert_response :success
        assert_empty JSON.parse(response.body)

        get api_v1_team_issues_path(@team), params: { updated_since: t.iso8601, include_archived: '1' },
                                            headers: @headers
        assert_response :success
        body = JSON.parse(response.body)
        assert_equal [archived.id], body.pluck('id')
        assert body.first['archived_at'].present?
      end

      test 'invalid updated_since returns 422 with X-Server-Time' do
        get api_v1_team_issues_path(@team), params: { updated_since: 'yesterday' }, headers: @headers

        assert_response :unprocessable_entity
        body = JSON.parse(response.body)
        assert_equal 'Unprocessable Entity', body['error']
        assert body['errors'].any?
      end

      test 'limit and after_id walk every issue once, including shared updated_at' do
        t = Time.utc(2026, 1, 1, 12)
        ids = Array.new(5) { |i| @team.issues.create!(title: "P#{i}", lane: @backlog, creator: @user) }.map(&:id)
        @issue.update_columns(updated_at: t - 1.day)
        Issue.where(id: ids).update_all(updated_at: t)
        seen = []
        after = nil
        pages = 0
        loop do
          query = { updated_since: t.iso8601, limit: 2 }
          query[:after_id] = after if after
          get api_v1_team_issues_path(@team), params: query, headers: @headers
          assert_response :success
          seen.concat(JSON.parse(response.body).pluck('id'))
          pages += 1
          after = response.headers['X-Next-After-Id']
          break unless after
        end
        assert_equal ids.sort, seen
        assert_equal 3, pages
      end

      test 'limit above 500 is clamped and last page has no X-Next-After-Id' do
        get api_v1_team_issues_path(@team), params: { limit: 100_000 }, headers: @headers

        assert_response :success
        assert_nil response.headers['X-Next-After-Id']
        assert_equal 1, JSON.parse(response.body).length
      end

      test 'unknown after_id returns 422' do
        get api_v1_team_issues_path(@team), params: { after_id: 0 }, headers: @headers

        assert_response :unprocessable_entity
      end

      # updated_at hygiene
      test 'adding a label via update makes the issue appear in the next updated_since pull' do
        label = @team.labels.create!(name: 'Bug', color: '#ff0000')
        @issue.update_columns(updated_at: 1.day.ago)
        cursor = 1.hour.ago

        patch api_v1_team_issue_path(@team, @issue), params: { issue: { label_ids: [label.id] } },
                                                     headers: @headers, as: :json
        assert_response :success

        get api_v1_team_issues_path(@team), params: { updated_since: cursor.utc.iso8601 }, headers: @headers
        assert_includes JSON.parse(response.body).pluck('id'), @issue.id
      end

      test 'removing a label via update makes the issue appear in the next updated_since pull' do
        label = @team.labels.create!(name: 'Bug', color: '#ff0000')
        @issue.labels << label
        @issue.update_columns(updated_at: 1.day.ago)
        cursor = 1.hour.ago

        patch api_v1_team_issue_path(@team, @issue), params: { issue: { label_ids: [] } },
                                                     headers: @headers, as: :json
        assert_response :success

        get api_v1_team_issues_path(@team), params: { updated_since: cursor.utc.iso8601 }, headers: @headers
        assert_includes JSON.parse(response.body).pluck('id'), @issue.id
      end

      # Index: include=detail
      test 'index without include=detail keeps the base shape' do
        get api_v1_team_issues_path(@team), headers: @headers

        assert_not JSON.parse(response.body).first.key?('description')
      end

      test 'index include=detail matches the show detailed shape' do
        parent = @team.issues.create!(title: 'Parent', lane: @backlog, creator: @user)
        other = @team.issues.create!(title: 'Other', lane: @backlog, creator: @user)
        @issue.update!(parent_issue: parent, description: 'Details')
        IssueDependency.create!(blocking_issue: other, blocked_issue: @issue)
        IssueDependency.create!(blocking_issue: @issue, blocked_issue: parent, kind: 'relates')

        get api_v1_team_issues_path(@team), params: { include: 'detail' }, headers: @headers
        listed = JSON.parse(response.body).find { |i| i['id'] == @issue.id }

        get api_v1_team_issue_path(@team, @issue), headers: @headers
        assert_equal JSON.parse(response.body), listed
        assert_equal 'Details', listed['description']
      end

      test 'index include=detail works with updated_since' do
        t = Time.utc(2026, 1, 1, 12)
        @issue.update_columns(updated_at: t - 1.day)
        newer = @team.issues.create!(title: 'Newer', lane: @backlog, creator: @user)
        newer.update_columns(updated_at: t + 1.minute)

        get api_v1_team_issues_path(@team), params: { include: 'detail', updated_since: t.iso8601 }, headers: @headers

        body = JSON.parse(response.body)
        assert_equal [newer.id], body.pluck('id')
        assert body.first.key?('description')
      end

      test 'index include=detail query count does not grow per issue' do
        count_queries = lambda do
          count = 0
          counter = ->(*, payload) { count += 1 unless %w[SCHEMA TRANSACTION].include?(payload[:name]) }
          ActiveRecord::Base.uncached do
            ActiveSupport::Notifications.subscribed(counter, 'sql.active_record') do
              get api_v1_team_issues_path(@team), params: { include: 'detail' }, headers: @headers
            end
          end
          count
        end

        # Preloads of empty associations are skipped, so seed one of each relation before measuring.
        parent = @team.issues.create!(title: 'Parent', lane: @backlog, creator: @user)
        add_linked = lambda do |title|
          issue = @team.issues.create!(title: title, lane: @backlog, creator: @user, parent_issue: parent)
          IssueDependency.create!(blocking_issue: parent, blocked_issue: issue)
          IssueDependency.create!(blocking_issue: issue, blocked_issue: @issue, kind: 'relates')
        end
        add_linked.call('Seed')

        count_queries.call # warm
        baseline = count_queries.call

        4.times { |i| add_linked.call("Extra #{i}") }

        assert_equal baseline, count_queries.call
      end

      # Index
      test 'lists issues' do
        get api_v1_team_issues_path(@team), headers: @headers

        assert_response :success
        issues = JSON.parse(response.body)
        assert_equal 1, issues.length
        assert_equal 'Existing issue', issues.first['title']
        assert_equal @issue.identifier, issues.first['identifier']
      end

      test 'filters issues by lane' do
        @team.issues.create!(title: 'Done issue', lane: @done, creator: @user)

        get api_v1_team_issues_path(@team), params: { lane_id: @backlog.id }, headers: @headers

        issues = JSON.parse(response.body)
        assert_equal 1, issues.length
        assert_equal 'Existing issue', issues.first['title']
      end

      test 'filters issues by assignee' do
        other_user = User.create!(name: 'Assignee', email: 'assignee@example.com', password: 'password')
        @team.team_memberships.create!(user: other_user)
        @team.issues.create!(title: 'Assigned', lane: @backlog, creator: @user, assignee: other_user)

        get api_v1_team_issues_path(@team), params: { assignee_id: other_user.id }, headers: @headers

        issues = JSON.parse(response.body)
        assert_equal 1, issues.length
        assert_equal 'Assigned', issues.first['title']
      end

      test 'filters issues by priority' do
        @team.issues.create!(title: 'Urgent', lane: @backlog, creator: @user, priority: :urgent)

        get api_v1_team_issues_path(@team), params: { priority: 'urgent' }, headers: @headers

        issues = JSON.parse(response.body)
        assert_equal 1, issues.length
        assert_equal 'Urgent', issues.first['title']
      end

      # Show
      test 'shows issue with details' do
        get api_v1_team_issue_path(@team, @issue), headers: @headers

        assert_response :success
        json = JSON.parse(response.body)
        assert_equal @issue.id, json['id']
        assert_equal 'Existing issue', json['title']
        assert json.key?('description')
      end

      test 'returns not found for non-existent issue' do
        get api_v1_team_issue_path(@team, 999_999), headers: @headers
        assert_response :not_found
      end

      # Create
      test 'creates issue with required params' do
        assert_difference 'Issue.count', 1 do
          post api_v1_team_issues_path(@team),
               params: { issue: { title: 'New issue', lane_id: @backlog.id } }.to_json,
               headers: @headers
        end

        assert_response :created
        json = JSON.parse(response.body)
        assert_equal 'New issue', json['title']
        assert_equal @user.id, json['creator']['id']
      end

      test 'creates issue with priority and assignee' do
        post api_v1_team_issues_path(@team),
             params: { issue: { title: 'Urgent task', lane_id: @backlog.id, priority: 'high',
                                assignee_id: @user.id } }.to_json,
             headers: @headers

        assert_response :created
        json = JSON.parse(response.body)
        assert_equal 'high', json['priority']
        assert_equal @user.id, json['assignee']['id']
      end

      test 'creating an issue assigned to another user notifies only the assignee' do
        other = User.create!(name: 'Other', email: 'api_create_other@example.com', password: 'password')
        @team.team_memberships.create!(user: other)

        assert_difference -> { Notification.where(action: 'assigned').count }, 1 do
          perform_enqueued_jobs do
            post api_v1_team_issues_path(@team),
                 params: { issue: { title: 'Assigned', lane_id: @backlog.id, assignee_id: other.id } }.to_json,
                 headers: @headers
          end
        end

        notification = Notification.find_by!(action: 'assigned')
        assert_equal other, notification.user
        assert_equal @user, notification.actor
        assert_match(/API User assigned you APT-\d+/, notification.message)
      end

      test 'creating an issue assigned to yourself or nobody sends no notification' do
        assert_no_difference -> { Notification.count } do
          perform_enqueued_jobs do
            [@user.id, nil].each do |assignee_id|
              post api_v1_team_issues_path(@team),
                   params: { issue: { title: 'Mine', lane_id: @backlog.id, assignee_id: assignee_id } }.to_json,
                   headers: @headers
              assert_response :created
            end
          end
        end
      end

      test 'creating an issue notifies other team admins with issue_created' do
        admin = User.create!(name: 'Ada', email: 'api_create_admin@example.com', password: 'password')
        @team.team_memberships.create!(user: admin, role: :admin)

        perform_enqueued_jobs do
          post api_v1_team_issues_path(@team),
               params: { issue: { title: 'Fresh', lane_id: @backlog.id } }.to_json, headers: @headers
        end

        notification = Notification.find_by!(action: 'issue_created')
        assert_equal admin, notification.user
        assert_equal @user, notification.actor
        assert_equal 1, Notification.where(action: 'issue_created').count
      end

      test 'returns validation errors for invalid issue' do
        post api_v1_team_issues_path(@team),
             params: { issue: { title: '', lane_id: @backlog.id } }.to_json,
             headers: @headers

        assert_response :unprocessable_entity
        json = JSON.parse(response.body)
        assert(json['errors'].any? { |e| e.include?('Title') })
      end

      # Update
      # Notifications
      def patch_issue_with_jobs(attrs)
        perform_enqueued_jobs do
          patch api_v1_team_issue_path(@team, @issue), params: { issue: attrs }.to_json, headers: @headers
        end
        assert_response :success
      end

      def notification_setup
        @assignee = User.create!(name: 'Assignee', email: 'api_assignee@example.com', password: 'password')
        @team.team_memberships.create!(user: @assignee)
        @creator = User.create!(name: 'Creator', email: 'api_creator@example.com', password: 'password')
        @team.team_memberships.create!(user: @creator)
        @issue.update_columns(creator_id: @creator.id)
      end

      test 'reassigning via the API notifies the new assignee and creator but not the actor' do
        notification_setup

        assert_difference -> { Notification.where(action: 'changed_assignee').count }, 2 do
          patch_issue_with_jobs(assignee_id: @assignee.id)
        end

        notified = Notification.where(issue: @issue, action: 'changed_assignee').pluck(:user_id)
        assert_equal [@assignee.id, @creator.id].sort, notified.sort
        assert_not_includes notified, @user.id
      end

      test 'lane change plus reassignment via the API tells the new assignee it is theirs' do
        notification_setup

        patch_issue_with_jobs(lane_id: @done.id, assignee_id: @assignee.id)

        mine = Notification.where(issue: @issue, user: @assignee)
        assert_equal ['changed_assignee'], mine.pluck(:action)
        assert_match(/changed assignee from Unassigned to Assignee/, mine.first.message)
        assert_equal ['changed_status'], Notification.where(issue: @issue, user: @creator).pluck(:action)
        assert_not Notification.exists?(issue: @issue, user: @user)
      end

      test 'status change via the API notifies the creator and assignee but not the actor' do
        notification_setup
        @issue.update_columns(assignee_id: @assignee.id)

        patch_issue_with_jobs(lane_id: @done.id)

        notified = Notification.where(issue: @issue, action: 'changed_status').pluck(:user_id)
        assert_equal [@assignee.id, @creator.id].sort, notified.sort
      end

      test 'priority change via the API notifies the creator and assignee but not the actor' do
        notification_setup
        @issue.update_columns(assignee_id: @assignee.id)

        patch_issue_with_jobs(priority: 'urgent')

        notified = Notification.where(issue: @issue, action: 'changed_priority').pluck(:user_id)
        assert_equal [@assignee.id, @creator.id].sort, notified.sort
      end

      test 'updates issue' do
        patch api_v1_team_issue_path(@team, @issue),
              params: { issue: { title: 'Updated title' } }.to_json,
              headers: @headers

        assert_response :success
        json = JSON.parse(response.body)
        assert_equal 'Updated title', json['title']
      end

      test 'sets completed_at when moving to Done lane' do
        patch api_v1_team_issue_path(@team, @issue),
              params: { issue: { lane_id: @done.id } }.to_json,
              headers: @headers

        assert_response :success
        @issue.reload
        assert_not_nil @issue.completed_at
      end

      test 'clears completed_at when moving out of Done lane' do
        @issue.update!(lane: @done, completed_at: 1.hour.ago)

        patch api_v1_team_issue_path(@team, @issue),
              params: { issue: { lane_id: @backlog.id } }.to_json,
              headers: @headers

        @issue.reload
        assert_nil @issue.completed_at
      end

      # Destroy
      test 'team member deletes an issue' do
        delete api_v1_team_issue_path(@team, @issue), headers: @headers
        assert_response :no_content

        get api_v1_team_issue_path(@team, @issue), headers: @headers
        assert_response :not_found
        get api_v1_team_issues_path(@team), headers: @headers
        assert_not_includes JSON.parse(response.body).pluck('id'), @issue.id
      end

      test 'delete with read-only token is forbidden' do
        read_only = ApiToken.generate_for(@user, scopes: %w[read])
        headers = { 'Authorization' => "Bearer #{read_only.raw_token}", 'Content-Type' => 'application/json' }
        delete api_v1_team_issue_path(@team, @issue), headers: headers
        assert_response :forbidden
        assert Issue.exists?(@issue.id)
      end

      test 'delete in a team outside the token is not found' do
        other_user = User.create!(name: 'Other', email: 'other_del@example.com', password: 'password')
        other_team = Workspace.create!(name: 'Other WS', owner: other_user).teams.create!(name: 'O', identifier: 'OTD')
        delete api_v1_team_issue_path(other_team, @issue), headers: @headers
        assert_response :not_found
      end

      test 'delete unknown issue is not found' do
        delete api_v1_team_issue_path(@team, 0), headers: @headers
        assert_response :not_found
      end

      test 'deleting an issue with a project enqueues velocity recalculation' do
        project = @team.projects.create!(name: 'Proj')
        @issue.update!(project: project)
        assert_enqueued_with(job: ProjectVelocityJob, args: [project.id]) do
          delete api_v1_team_issue_path(@team, @issue), headers: @headers
        end
      end

      # Sub-issues
      test 'list rows carry parent_issue_id and detail lists direct sub-issues' do
        child = @team.issues.create!(title: 'Child', lane: @backlog, creator: @user, parent_issue: @issue)
        @team.issues.create!(title: 'Archived child', lane: @backlog, creator: @user, parent_issue: @issue,
                             archived_at: Time.current)

        get api_v1_team_issues_path(@team), headers: @headers
        row = JSON.parse(response.body).find { |i| i['id'] == child.id }
        assert_equal @issue.id, row['parent_issue_id']

        get api_v1_team_issue_path(@team, @issue), headers: @headers
        sub_issues = JSON.parse(response.body)['sub_issues']
        assert_equal [child.identifier], sub_issues.pluck('identifier')
        assert_equal 'Backlog', sub_issues.first.dig('lane', 'name')
      end

      test 'index filters by parent_issue_id, with none meaning top-level' do
        child = @team.issues.create!(title: 'Child', lane: @backlog, creator: @user, parent_issue: @issue)

        get api_v1_team_issues_path(@team), params: { parent_issue_id: @issue.id }, headers: @headers
        assert_equal [child.id], JSON.parse(response.body).pluck('id')

        get api_v1_team_issues_path(@team), params: { parent_issue_id: 'none' }, headers: @headers
        assert_equal [@issue.id], JSON.parse(response.body).pluck('id')
      end

      test 'update rejects a circular parent' do
        child = @team.issues.create!(title: 'Child', lane: @backlog, creator: @user, parent_issue: @issue)

        patch api_v1_team_issue_path(@team, @issue),
              params: { issue: { parent_issue_id: child.id } }.to_json, headers: @headers

        assert_response :unprocessable_entity
        assert_match(/circular/, response.body)
        assert_nil @issue.reload.parent_issue_id
      end

      # Project payload carries the project's team
      test 'show serialises the project with its team' do
        project = @team.projects.create!(name: 'Same Team Proj')
        @issue.update!(project: project)

        get api_v1_team_issue_path(@team, @issue), headers: @headers

        assert_equal({ 'id' => project.id, 'name' => 'Same Team Proj', 'team' => { 'id' => @team.id, 'key' => 'APT' } },
                     JSON.parse(response.body)['project'])
      end

      test 'show serialises a cross-team issue project as the other team' do
        other_team = @workspace.teams.create!(name: 'Team B', identifier: 'TMB')
        other_project = other_team.projects.create!(name: 'B Proj')
        @issue.update_columns(project_id: other_project.id)

        get api_v1_team_issue_path(@team, @issue), headers: @headers

        expected = { 'id' => other_project.id, 'name' => 'B Proj', 'team' => { 'id' => other_team.id, 'key' => 'TMB' } }
        assert_equal expected, JSON.parse(response.body)['project']
      end

      test 'issue with no project still serialises project as null' do
        get api_v1_team_issue_path(@team, @issue), headers: @headers

        assert_nil JSON.parse(response.body)['project']
      end

      test 'list rows include project team without N+1 queries' do
        other_team = @workspace.teams.create!(name: 'Team B', identifier: 'TMB')
        build = lambda do |n|
          n.times do |i|
            proj = (i.even? ? @team : other_team).projects.create!(name: "P#{n}-#{i}")
            issue = @team.issues.create!(title: "I#{n}-#{i}", lane: @backlog, creator: @user)
            issue.update_columns(project_id: proj.id)
          end
        end
        count_queries = lambda do
          count = 0
          counter = ->(*, payload) { count += 1 unless %w[SCHEMA TRANSACTION].include?(payload[:name]) }
          ActiveSupport::Notifications.subscribed(counter, 'sql.active_record') do
            get api_v1_team_issues_path(@team), headers: @headers
          end
          count
        end

        build.call(2)
        small = count_queries.call
        build.call(6)
        large = count_queries.call

        assert_equal small, large
        rows = JSON.parse(response.body).select { |r| r['project'] }
        assert_includes rows.map { |r| r['project']['team']['key'] }, 'TMB'
      end

      # Cross-team projects: project eligibility
      def setup_cross_team
        @team_b = @workspace.teams.create!(name: 'Team B', identifier: 'TMB')
        @team_b.lanes.create!(name: 'Backlog', position: 0)
        @project_b = @team_b.projects.create!(name: 'B project')
        @project_a = @team.projects.create!(name: 'A project')
        @team_b.team_memberships.create!(user: @user) # @user is "Carol": in A and B
        @alice = User.create!(name: 'Alice', email: 'alice_xt@example.com', password: 'password')
        @team.team_memberships.create!(user: @alice)
      end

      test 'member of both teams can create an issue on A in a B project' do
        setup_cross_team
        body = { title: 'X', lane_id: @backlog.id, project_id: @project_b.id }.to_json
        post api_v1_team_issues_path(@team), params: body, headers: @headers
        assert_response :created
        assert_equal @project_b.id, Issue.find(JSON.parse(response.body)['id']).project_id
      end

      test 'member of both teams can update an A issue into a B project' do
        setup_cross_team
        patch api_v1_team_issue_path(@team, @issue), params: { project_id: @project_b.id }.to_json, headers: @headers
        assert_response :success
        assert_equal @project_b.id, @issue.reload.project_id
      end

      test 'user in A only gets 422 for a B project' do
        setup_cross_team
        headers = api_headers_for(@alice)
        patch api_v1_team_issue_path(@team, @issue), params: { project_id: @project_b.id }.to_json, headers: headers
        assert_response :unprocessable_entity
        assert_includes JSON.parse(response.body)['errors'], 'project_id is not a project you can use'
        assert_nil @issue.reload.project_id
      end

      test 'token scoped to A only gets 422 for a B project even when the user is in B' do
        setup_cross_team
        token = ApiToken.generate_for(@user)
        token.scope_to_teams!(Team.where(id: @team.id))
        headers = { 'Authorization' => "Bearer #{token.raw_token}", 'Content-Type' => 'application/json' }
        body = { title: 'X', lane_id: @backlog.id, project_id: @project_b.id }.to_json
        post api_v1_team_issues_path(@team), params: body, headers: headers
        assert_response :unprocessable_entity
        assert_includes JSON.parse(response.body)['errors'], 'project_id is not a project you can use'
      end

      test 'non-existent project_id gets the same 422' do
        setup_cross_team
        patch api_v1_team_issue_path(@team, @issue), params: { project_id: 0 }.to_json, headers: @headers
        assert_response :unprocessable_entity
        assert_includes JSON.parse(response.body)['errors'], 'project_id is not a project you can use'
      end

      test 'same-team project and null project_id still work' do
        setup_cross_team
        patch api_v1_team_issue_path(@team, @issue), params: { project_id: @project_a.id }.to_json, headers: @headers
        assert_response :success
        assert_equal @project_a.id, @issue.reload.project_id
        patch api_v1_team_issue_path(@team, @issue), params: { project_id: nil }.to_json, headers: @headers
        assert_response :success
        assert_nil @issue.reload.project_id
      end

      test 'other keys keep the does not belong to this team message' do
        setup_cross_team
        other_lane = @team_b.lanes.first
        patch api_v1_team_issue_path(@team, @issue), params: { lane_id: other_lane.id }.to_json, headers: @headers
        assert_response :unprocessable_entity
        assert_includes JSON.parse(response.body)['errors'], 'lane_id does not belong to this team'
      end

      test 'B-scoped token shows a cross-team issue at its own team route' do
        get api_v1_team_issue_path(@xt_team_b, @xt_issue), headers: @xt_bob_headers

        assert_response :success
        assert_equal @xt_issue.id, response.parsed_body['id']
      end

      test 'B-scoped token gets 404 on A routes, plain A issues, and after the issue leaves B project' do
        get api_v1_team_issue_path(@xt_team_a, @xt_issue), headers: @xt_bob_headers
        assert_response :not_found
        get api_v1_team_issue_path(@xt_team_b, @xt_other), headers: @xt_bob_headers
        assert_response :not_found
        xt_remove_from_project_b
        get api_v1_team_issue_path(@xt_team_b, @xt_issue), headers: @xt_bob_headers
        assert_response :not_found
      end

      test 'B-scoped token sees A-only related issues as inaccessible and B-project ones in full' do
        setup_xt_relations

        get api_v1_team_issue_path(@xt_team_b, @xt_issue), headers: @xt_bob_headers

        body = response.parsed_body
        assert_equal stub_for(@xt_hidden), body['parent_issue']
        assert_equal [stub_for(@xt_blocker).merge('dependency_id' => @xt_blocker_dep.id)], body['blocking_issues']
        assert_equal [stub_for(@xt_blocked).merge('dependency_id' => @xt_blocked_dep.id)], body['blocked_issues']
        assert_equal [stub_for(@xt_related).merge('dependency_id' => @xt_related_dep.id, 'direction' => 'relates')],
                     body['related_issues']
        assert_equal [stub_for(@xt_dup).merge('dependency_id' => @xt_dup_dep.id, 'direction' => 'duplicates')],
                     body['duplicates']
        assert_includes body['sub_issues'], stub_for(@xt_hidden_sub)
      end

      test 'B-scoped token sees an openable related issue as accessible and complete' do
        setup_xt_relations

        get api_v1_team_issue_path(@xt_team_b, @xt_issue), headers: @xt_bob_headers

        open_sub = response.parsed_body['sub_issues'].find { |s| s['id'] == @xt_open.id }
        assert_equal true, open_sub['accessible']
        assert_equal 'Open sub', open_sub['title']
        assert_equal 'Backlog', open_sub['lane']['name']
      end

      test 'home team reader gets accessible true on every related entry' do
        setup_xt_relations
        alice_headers = api_headers_for(@xt_alice)

        get api_v1_team_issue_path(@xt_team_a, @xt_issue), headers: alice_headers

        body = response.parsed_body
        entries = [body['parent_issue'], *body['sub_issues'], *body['blocking_issues'], *body['blocked_issues'],
                   *body['related_issues'], *body['duplicates']]
        assert_equal 7, entries.size
        assert(entries.all? { |e| e['accessible'] == true })
        assert_equal 'Hidden parent', body['parent_issue']['title']
      end

      def stub_for(issue)
        { 'id' => issue.id, 'identifier' => issue.identifier, 'title' => nil, 'accessible' => false }
      end

      def xt_a_issue(title, **attrs)
        @xt_team_a.issues.create!(title: title, lane: @xt_lane_a, creator: @xt_alice, **attrs)
      end

      def setup_xt_relations
        @xt_hidden = xt_a_issue('Hidden parent')
        @xt_hidden_sub = xt_a_issue('Hidden sub', parent_issue: @xt_issue)
        @xt_open = xt_a_issue('Open sub', project: @xt_project_b, parent_issue: @xt_issue)
        @xt_issue.update!(parent_issue: @xt_hidden)
        @xt_blocker = xt_a_issue('Blocker')
        @xt_blocked = xt_a_issue('Blocked')
        @xt_related = xt_a_issue('Related')
        @xt_dup = xt_a_issue('Dup')
        @xt_blocker_dep = IssueDependency.create!(blocking_issue: @xt_blocker, blocked_issue: @xt_issue)
        @xt_blocked_dep = IssueDependency.create!(blocking_issue: @xt_issue, blocked_issue: @xt_blocked)
        @xt_related_dep = IssueDependency.create!(blocking_issue: @xt_issue, blocked_issue: @xt_related,
                                                  kind: 'relates')
        @xt_dup_dep = IssueDependency.create!(blocking_issue: @xt_issue, blocked_issue: @xt_dup, kind: 'duplicates')
      end
    end
  end
end
