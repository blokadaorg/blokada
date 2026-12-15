# frozen_string_literal: true

# The release-day rules of the app-rollout skill (blokadaorg/workflows), as
# code so release-day.yml can apply them without an agent session: keep this
# week's candidate when one exists, else pick the newest build whose CI
# Release run is fully green. Pure functions over data the caller fetched, so
# test-release-pick.rb checks them without the network.
module ReleasePick
  VERSION = /\A\d{2}\.\d{1,2}\.(\d+)\z/

  class Error < StandardError; end

  # The open release milestone whose version has no record tag yet: this
  # week's candidate, picked earlier and never re-picked. Older release
  # milestones stay open after their release until their issues are closed,
  # so an open milestone alone does not mean a candidate.
  # milestones: [{"number", "title"}]; record_tags: ["26.12.1286", ...]
  def self.candidate(milestones, record_tags)
    open = milestones.select { |m| m["title"].to_s.match?(VERSION) && !record_tags.include?(m["title"]) }
    raise Error, "more than one open release milestone without a record tag: #{open.map { |m| m["title"] }.join(", ")}" if open.size > 1

    open.first
  end

  # The highest build number among the record tags, or 0 before the first.
  def self.last_released(record_tags)
    record_tags.filter_map { |t| t[VERSION, 1]&.to_i }.max || 0
  end

  # Why a build cannot ship, or nil when its CI Release run is fully green.
  # run: {"status", "conclusion", "jobs" => [{"name", "conclusion"}]} or nil.
  def self.ci_problem(run)
    return "no CI Release run" if run.nil?
    return "CI Release still #{run["status"]}" unless run["status"] == "completed"
    return "CI Release #{run["conclusion"]}" unless run["conclusion"] == "success"

    # A skipped upload job leaves the run green with a store missing the build.
    bad = (run["jobs"] || []).reject { |j| j["conclusion"] == "success" }
    return "CI Release jobs not green: #{bad.map { |j| "#{j["name"]} #{j["conclusion"]}" }.join(", ")}" if bad.any?
    return "CI Release run has no jobs" if (run["jobs"] || []).empty?

    nil
  end

  # Picks the newest shippable build above the last release.
  # builds: [{"n", "sha", "version"}], newest first not required.
  # run_for: ->(build) { run hash or nil }, called newest first and only until
  # a pick, so the caller fetches jobs lazily.
  # Returns {"build", "version", "sha", "skipped" => ["N: reason"]}; build nil
  # when nothing newer than the last release is shippable.
  def self.pick(builds, last_released:, run_for:)
    skipped = []
    seen_shas = {}
    builds.sort_by { |b| -b["n"] }.each do |b|
      next if b["n"] <= last_released

      # When a rerun of all jobs allocated a newer number for the same commit,
      # the older tag is an orphan that no store holds.
      if seen_shas[b["sha"]]
        skipped << "#{b["n"]}: orphan, build #{seen_shas[b["sha"]]} is the same commit"
        next
      end
      seen_shas[b["sha"]] = b["n"]

      unless b["version"].to_s.match?(VERSION) && b["version"][VERSION, 1].to_i == b["n"]
        skipped << "#{b["n"]}: tag names version '#{b["version"]}'"
        next
      end
      problem = ci_problem(run_for.call(b))
      if problem
        skipped << "#{b["n"]}: #{problem}"
        next
      end
      return { "build" => b["n"], "version" => b["version"], "sha" => b["sha"], "skipped" => skipped }
    end
    { "build" => nil, "version" => nil, "sha" => nil, "skipped" => skipped }
  end
end
