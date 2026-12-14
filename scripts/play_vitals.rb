# frozen_string_literal: true

# Reads per-version, per-day crash and ANR data from the Play Developer
# Reporting API for scripts/vitals_gate.rb. A port of the support connector's
# play_vitals_get (blokadaorg/support play_vitals.go), returning the same
# hash, so the gate judges exactly what the steward used to see.
#
# The HTTP call is injected (a lambda taking method, path and body and
# returning the parsed JSON), so scripts/test-vitals-gate.rb covers the
# parsing without a network. PlayVitals.http builds the real one.
require "json"
require "net/http"
require "uri"
require "time"

module PlayVitals
  BASE = "https://playdeveloperreporting.googleapis.com/v1beta1"
  SCOPE = "https://www.googleapis.com/auth/playdeveloperreporting"
  ZONE = "America/Los_Angeles" # the only timezone the API supports for DAILY
  PAGE_SIZE = 1000
  MAX_PAGES = 50
  REPORT_TYPES = %w[CRASH APPLICATION_NOT_RESPONDING].freeze

  SETS = {
    "crash" => { resource: "crashRateMetricSet", rate: "crashRate", percv: "userPerceivedCrashRate" },
    "anr" => { resource: "anrRateMetricSet", rate: "anrRate", percv: "userPerceivedAnrRate" },
    "errors" => { resource: "errorCountMetricSet" }
  }.freeze

  class Error < StandardError; end

  # Returns the play_vitals_get hash for days of data before the oldest set's
  # end. Any upstream failure raises Error.
  def self.fetch(package, days:, call:)
    ends = SETS.keys.to_h { |name| [name, freshness(package, name, call)] }
    start = ends.values.min - (days * 86_400)

    rows = {}
    %w[crash anr].each do |name|
      query(package, name, start, ends[name], %w[versionCode], ["distinctUsers", SETS[name][:rate], SETS[name][:percv]],
            call) do |date, dims, values|
        key = [date, dims["versionCode"]]
        row = rows[key] ||= { "date" => date, "version_code" => dims["versionCode"] }
        raise Error, "duplicate #{name} row for version #{key[1]} on #{date}" if row.key?("#{name}_distinct_users")

        row["#{name}_distinct_users"] = values["distinctUsers"]
        row["#{name}_rate"] = values[SETS[name][:rate]]
        row["user_perceived_#{name}_rate"] = values[SETS[name][:percv]]
      end
    end

    errors = []
    seen = {}
    query(package, "errors", start, ends["errors"], %w[reportType versionCode issueId], %w[errorReportCount distinctUsers],
          call) do |date, dims, values|
      next unless REPORT_TYPES.include?(dims["reportType"])

      key = [date, dims["versionCode"], dims["reportType"], dims["issueId"]]
      raise Error, "duplicate error row for version #{key[1]} issue #{key[3]} on #{date}" if seen[key]

      seen[key] = true
      errors << { "date" => date, "version_code" => key[1], "report_type" => key[2], "issue_id" => key[3],
                  "report_count" => values["errorReportCount"], "distinct_users" => values["distinctUsers"] }
    end

    {
      "package" => package,
      "freshness" => ends.transform_values { |e| { "latest_data_date" => day(e - 86_400) } },
      "rows" => rows.values.sort_by { |r| [r["date"], r["version_code"].to_i] },
      "error_counts" => errors.sort_by { |e| [e["date"], e["version_code"].to_i, e["report_type"], e["issue_id"]] }
    }
  end

  # The exclusive end of a set's DAILY data, as a UTC midnight standing for the
  # Play day. Play can end a set mid-day (01:00 for errors on 2026-12-10); that
  # day is partial, so the data ends at its midnight.
  def self.freshness(package, name, call)
    res = call.call(:get, "/apps/#{package}/#{SETS[name][:resource]}", nil)
    daily = (res.dig("freshnessInfo", "freshnesses") || []).find { |f| f["aggregationPeriod"] == "DAILY" }
    raise Error, "#{name} freshness for #{package} has no DAILY entry" if daily.nil?

    date(daily["latestEndTime"], midnight: false)
  end

  def self.query(package, name, start, finish, dims, metrics, call)
    body = {
      "timelineSpec" => { "aggregationPeriod" => "DAILY", "startTime" => stamp(start), "endTime" => stamp(finish) },
      "dimensions" => dims, "metrics" => metrics, "pageSize" => PAGE_SIZE
    }
    MAX_PAGES.times do
      res = call.call(:post, "/apps/#{package}/#{SETS[name][:resource]}:query", body)
      (res["rows"] || []).each do |r|
        d = day(date(r["startTime"], midnight: true))
        values = (r["dimensions"] || []).to_h { |x| [x["dimension"], x["stringValue"] || x["int64Value"]] }
        dims.each { |want| raise Error, "#{name} row on #{d} has no #{want}" if values[want].to_s.empty? }
        metrics_out = (r["metrics"] || []).to_h { |m| [m["metric"], decimal(m)] }
        yield d, values, metrics_out
      end
      token = res["nextPageToken"].to_s
      return if token.empty?
      raise Error, "#{name} query repeated a page token" if token == body["pageToken"]

      body["pageToken"] = token
    end
    raise Error, "#{name} query for #{package} exceeded #{MAX_PAGES} pages"
  end

  # A Play DateTime as a UTC midnight standing for its Play day. Row dates must
  # be midnight; a freshness end is cut back to its day.
  def self.date(dt, midnight:)
    raise Error, "missing date" unless dt.is_a?(Hash)

    zone = dt.dig("timeZone", "id")
    raise Error, "unexpected timezone in #{dt}" if dt["utcOffset"] || (zone && zone != ZONE)
    if midnight && %w[hours minutes seconds].any? { |k| dt[k].to_i != 0 }
      raise Error, "DAILY row time is not midnight: #{dt}"
    end

    t = Time.utc(dt["year"].to_i, dt["month"].to_i, dt["day"].to_i)
    raise Error, "invalid date #{dt}" unless t.year == dt["year"].to_i && t.month == dt["month"].to_i && t.day == dt["day"].to_i

    t
  rescue ArgumentError
    raise Error, "invalid date #{dt}"
  end

  def self.stamp(t) = { "year" => t.year, "month" => t.month, "day" => t.day, "timeZone" => { "id" => ZONE } }
  def self.day(t) = t.strftime("%Y-%m-%d")

  # An absent decimalValue is missing; an empty value is a real zero
  # (google.type.Decimal defines "" as 0).
  def self.decimal(metric)
    dv = metric["decimalValue"]
    return nil if dv.nil?
    return 0.0 if dv["value"].to_s.empty?

    v = Float(dv["value"])
    raise Error, "invalid #{metric['metric']} value #{dv['value'].inspect}" if v.nan? || v.infinite?

    v
  rescue ArgumentError
    raise Error, "invalid #{metric['metric']} value #{dv['value'].inspect}"
  end

  # The real call: a service account key with the reporting scope.
  def self.http(json_key)
    require "googleauth"
    creds = File.open(json_key) { |f| Google::Auth::ServiceAccountCredentials.make_creds(json_key_io: f, scope: SCOPE) }
    token = creds.fetch_access_token!.fetch("access_token")
    lambda do |method, path, body|
      uri = URI("#{BASE}#{path}")
      req = method == :get ? Net::HTTP::Get.new(uri) : Net::HTTP::Post.new(uri)
      req["Authorization"] = "Bearer #{token}"
      if body
        req["Content-Type"] = "application/json"
        req.body = JSON.generate(body)
      end
      res = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 15, read_timeout: 30) { |h| h.request(req) }
      unless res.is_a?(Net::HTTPSuccess)
        hint = res.code == "403" ? " (the key's account needs 'View app information' in Play Console and the Reporting API enabled in its project)" : ""
        raise Error, "#{method.upcase} #{path}: HTTP #{res.code} #{res.body.to_s[0, 300]}#{hint}"
      end
      JSON.parse(res.body)
    end
  end
end
