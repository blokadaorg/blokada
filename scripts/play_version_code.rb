# frozen_string_literal: true

# Whether a Play store version code can be released, judged from the codes
# Play lists for the package. Free of the fastlane runtime so
# test-play-version-code.rb covers it in PR CI.
#
# The list is not every upload: edits.bundles.list leaves out a bundle once a
# newer release supersedes it on its track, though the bundle explorer still
# shows it and it stays releasable by version code. Build 1286 was refused
# this way after 1287-1291 replaced it on internal. So a code below the newest
# listed one may be a superseded upload, and only a code above every listed
# one is surely never uploaded. Play's own track update rejects the rest.
module PlayVersionCode
  # :listed, :maybe_superseded or :never_uploaded
  def self.verdict(listed_codes, version_code)
    return :listed if listed_codes.include?(version_code)
    return :maybe_superseded if !listed_codes.empty? && version_code < listed_codes.max

    :never_uploaded
  end
end
