# Tombstones for records destroyed in a team since a given time (see DeletedFeed).
#
# A Source ties a version to a team: TEAM_ID_SCOPE matches `object.team_id`; records without a
# team id pass a `scope` lambda (given the versions relation and the team) that resolves it another
# way, for example through the parent issue or project id stored in `object`.
class TeamDeletedFeed < DeletedFeed
  TEAM_ID_SCOPE = lambda { |versions, team|
    versions.where("versions.object ->> 'team_id' = ?", team.id.to_s)
  }

  # Resolves a version to a team through a parent id stored in `object`. The parent may be gone
  # too when it was deleted in the same cascade, so its own destroy version is checked as well.
  # Stays a relation so it can be OR'd with the other sources.
  PARENT_TEAM_SCOPE = lambda { |parent_class, key|
    lambda { |versions, team|
      live = parent_class.where(team_id: team.id).select(:id)
      gone = PaperTrail::Version.where(item_type: parent_class.name, event: 'destroy')
                                .where("versions.object ->> 'team_id' = ?", team.id.to_s)
                                .select(:item_id)
      versions.where('(versions.object ->> ?)::bigint IN (?) OR (versions.object ->> ?)::bigint IN (?)',
                     key, live, key, gone)
    }
  }

  # ids of the team's projects: [live, deleted]
  PROJECT_IDS = lambda { |team|
    gone = PaperTrail::Version.where(item_type: 'Project', event: 'destroy')
                              .where("versions.object ->> 'team_id' = ?", team.id.to_s)
                              .select(:item_id)
    [Project.where(team_id: team.id).select(:id), gone]
  }

  # An issue is in the feed when it belongs to the team, or sat in one of the team's projects
  # (a cross-team issue; see GLOSSARY.md).
  ISSUE_SCOPE = lambda { |versions, team|
    live, gone = PROJECT_IDS.call(team)
    versions.where("versions.object ->> 'team_id' = ?", team.id.to_s)
            .or(versions.where('(versions.object ->> ?)::bigint IN (?)', 'project_id', live))
            .or(versions.where('(versions.object ->> ?)::bigint IN (?)', 'project_id', gone))
  }

  # Comments on an issue in the feed (the issue still live, or gone with its destroy version).
  ISSUE_COMMENT_SCOPE = lambda { |versions, team|
    live, gone = PROJECT_IDS.call(team)
    live_issues = Issue.where(team_id: team.id).or(Issue.where(project_id: live))
                       .or(Issue.where(project_id: gone)).select(:id)
    gone_issues = ISSUE_SCOPE.call(PaperTrail::Version.where(item_type: 'Issue', event: 'destroy'), team)
                             .select(:item_id)
    versions.where('(versions.object ->> ?)::bigint IN (?) OR (versions.object ->> ?)::bigint IN (?)',
                   'issue_id', live_issues, 'issue_id', gone_issues)
  }

  # A comment belongs to exactly one of issue or project.
  COMMENT_SCOPE = lambda { |versions, team|
    ISSUE_COMMENT_SCOPE.call(versions, team)
                       .or(PARENT_TEAM_SCOPE.call(Project, 'project_id').call(versions, team))
  }

  # Blocking and blocked issues share a team, so the blocking side is enough.
  DEPENDENCY_SCOPE = PARENT_TEAM_SCOPE.call(Issue, 'blocking_issue_id')

  SOURCES = [
    Source.new(item_type: 'Issue', scope: ISSUE_SCOPE),
    Source.new(item_type: 'Project', scope: TEAM_ID_SCOPE),
    Source.new(item_type: 'Comment', scope: COMMENT_SCOPE),
    Source.new(item_type: 'IssueDependency', scope: DEPENDENCY_SCOPE),
    Source.new(item_type: 'Label', scope: TEAM_ID_SCOPE),
    Source.new(item_type: 'RecurringIssue', scope: TEAM_ID_SCOPE)
  ].freeze

  private

  def scope_source(versions, source)
    source.scope.call(versions, @owner)
  end
end
