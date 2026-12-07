module Hosts
  # Replaces a Host's Terminal rows with the report and queues the "needs you" push for the notify
  # list. Rows for Terminals that stay keep their id (and push rate-cap stamp); the rest are dropped.
  class ApplyReport < Service
    Result = Struct.new(:errors) do
      def ok? = errors.empty?
    end

    def initialize(host:, protocol_version:, status:, terminals:, notify:)
      @host = host
      @protocol_version = protocol_version
      @status = status
      @terminals = Array(terminals)
      @notify = Array(notify).map(&:to_s)
    end

    def call
      errors = validate
      return Result.new(errors) if errors.any?

      Host.transaction do
        @host.update!(protocol_version: @protocol_version, status: @status, reported_at: Time.current)
        sync_terminals
      end
      enqueue_push
      Result.new([])
    end

    private

    def validate
      errors = []
      errors << 'protocol_version must be a positive integer' unless valid_protocol_version?
      errors << "status must be one of #{Host::STATUSES.join(', ')}" unless Host::STATUSES.include?(@status)
      errors.concat(terminal_errors)
    end

    def valid_protocol_version?
      @protocol_version.is_a?(Integer) && @protocol_version.positive?
    end

    def terminal_errors
      ids = @terminals.map { |t| t[:id].to_s }
      [
        ('terminal ids must be present' if ids.any?(&:blank?)),
        ('terminal ids must be unique' if ids.uniq.size != ids.size),
        ("terminal state must be one of #{HostTerminal::STATES.join(', ')}" if bad_state?)
      ].compact
    end

    def bad_state?
      @terminals.any? { |t| HostTerminal::STATES.exclude?(t[:state]) }
    end

    def sync_terminals
      wanted = @terminals.to_h { |t| [t[:id].to_s, t[:state]] }
      @host.host_terminals.where.not(terminal_id: wanted.keys).delete_all
      existing = @host.host_terminals.index_by(&:terminal_id)
      wanted.each do |terminal_id, state|
        row = existing[terminal_id] || @host.host_terminals.build(terminal_id: terminal_id)
        row.update!(state: state)
      end
    end

    def enqueue_push
      ids = @notify & @terminals.map { |t| t[:id].to_s }
      HostNeedsYouPushJob.perform_later(@host.id, ids) if ids.any?
    end
  end
end
