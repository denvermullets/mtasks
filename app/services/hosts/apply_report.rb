module Hosts
  # Validates a Host's report, replaces its Terminal rows with it, queues the iOS "needs you" push
  # for the notify list and tells the owner's Live connection (ADR 0015) which Terminals entered or
  # left Needs you. The report is the raw body, string keys. Only the fields below are
  # accepted: anything else (names, working directories, Tabs, the Mac name) is refused rather than
  # silently dropped, so a client can't believe it is sending content that Rails keeps.
  class ApplyReport < Service
    REPORT_KEYS = %w[host_id protocol_version status terminals notify].freeze
    TERMINAL_KEYS = %w[id state].freeze
    MAX_TERMINALS = 1000
    MAX_TERMINAL_ID_LENGTH = 128

    Result = Struct.new(:errors) do
      def ok? = errors.empty?
    end

    def initialize(host:, report:)
      @host = host
      @report = report
    end

    def call
      errors = validate
      return Result.new(errors) if errors.any?

      was_needs_you = nil
      Host.transaction do
        was_needs_you = @host.host_terminals.where(state: 'needs_you').pluck(:terminal_id)
        @host.update!(protocol_version: @report['protocol_version'], status: @report['status'],
                      reported_at: Time.current)
        sync_terminals
      end
      enqueue_push
      deliver_live(was_needs_you)
      Result.new([])
    end

    private

    def terminals = @report['terminals']
    def notify = @report['notify'] || []

    def validate
      extra = @report.keys - REPORT_KEYS
      return ["unknown fields: #{extra.join(', ')}"] if extra.any?

      errors = scalar_errors
      shape = terminals_shape_error
      return errors << shape if shape

      errors.concat(terminal_errors)
      errors.concat(notify_errors)
    end

    def scalar_errors
      [
        host_id_error,
        ('protocol_version must be a positive integer' unless valid_protocol_version?),
        ("status must be one of #{Host::STATUSES.join(', ')}" unless Host::STATUSES.include?(@report['status']))
      ].compact
    end

    def host_id_error
      return 'host_id is required' if @report['host_id'].blank?

      'host_id does not match the Host in the path' if @report['host_id'].to_s != @host.id.to_s
    end

    def valid_protocol_version?
      version = @report['protocol_version']
      version.is_a?(Integer) && version.positive?
    end

    def terminals_shape_error
      return 'terminals must be a list' unless terminals.is_a?(Array)
      return "terminals is limited to #{MAX_TERMINALS}" if terminals.size > MAX_TERMINALS
      return if terminals.all? { |t| t.is_a?(Hash) && (t.keys - TERMINAL_KEYS).empty? }

      'each terminal accepts only id and state'
    end

    def terminal_errors
      ids = terminals.pluck('id')
      [
        ("terminal ids must be strings of 1-#{MAX_TERMINAL_ID_LENGTH} characters" unless valid_ids?(ids)),
        ('terminal ids must be unique' if ids.uniq.size != ids.size),
        ("terminal state must be one of #{HostTerminal::STATES.join(', ')}" if bad_state?)
      ].compact
    end

    def valid_ids?(ids)
      ids.all? { |id| id.is_a?(String) && id.present? && id.length <= MAX_TERMINAL_ID_LENGTH }
    end

    def bad_state?
      terminals.any? { |t| HostTerminal::STATES.exclude?(t['state']) }
    end

    def notify_errors
      return ['notify must be a list'] unless notify.is_a?(Array)
      return [] if notify.all?(String) && (notify - terminals.pluck('id')).empty?

      ['notify must list Terminal ids present in terminals']
    end

    def sync_terminals
      @host.host_terminals.where.not(terminal_id: terminals.pluck('id')).delete_all
      return if terminals.empty?

      rows = terminals.map { |t| { host_id: @host.id, terminal_id: t['id'], state: t['state'] } }
      HostTerminal.upsert_all(rows, unique_by: %i[host_id terminal_id])
    end

    def enqueue_push
      HostNeedsYouPushJob.perform_later(@host.id, notify.uniq) if notify.any?
    end

    # `needs_you` shares the 60 s per-Terminal cap (ADR 0012) through its own `live` claim, so it
    # never uses up the APNs slot. Cleared is never capped: a phone must always be able to drop a
    # stale "A Terminal needs you".
    def deliver_live(was_needs_you)
      TerminalPushClaim.claim(@host, notify.uniq, channel: 'live').each do |terminal_id|
        LiveChannel.deliver(@host.user, 'needs_you', host_id: @host.id, terminal_id: terminal_id)
      end
      (was_needs_you - now_needs_you).each do |terminal_id|
        LiveChannel.deliver(@host.user, 'needs_you.cleared', host_id: @host.id, terminal_id: terminal_id)
      end
    end

    def now_needs_you
      terminals.select { |t| t['state'] == 'needs_you' }.pluck('id')
    end
  end
end
