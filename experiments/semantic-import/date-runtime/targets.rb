# Explicit pinned Date source targets (earned 3.5.1 baseline vs actual Fizzy 3.6.0).
# No silent version substitution or cross-version profile reuse.
require "digest"

module DateRuntimeTargets
  TARGETS = {
    "3.5.1" => {
      label: "EARNED_BASELINE_DATE_3_5_1",
      date_core_sha256: "c924c97b67cbe87cb1d1f48197547bfd5d0ecc2007bab5788505908a6b744aa5",
      date_tmx_sha256: "b996d1ff7e217b92574bf1bf0e9ab46eb0d97daba17da999a0355f6787623b29",
      source_dir: -> { File.expand_path("../date-init/vendor", __dir__) },
    },
    "3.6.0" => {
      label: "ACTUAL_FIZZY_TARGET_DATE_3_6_0",
      date_core_sha256: "f96d2c694804a9a36e91f34ff0d747b36ddff9a3e20f6e286ffb17030efe2d31",
      date_tmx_sha256: "b996d1ff7e217b92574bf1bf0e9ab46eb0d97daba17da999a0355f6787623b29",
      source_dir: lambda {
        gem "date", "= 3.6.0"
        File.join(Gem.loaded_specs.fetch("date").full_gem_path, "ext/date")
      },
    },
  }.freeze

  def self.resolve(version)
    target = TARGETS.fetch(version) { raise "unsupported Date target #{version.inspect}; expected 3.5.1 or 3.6.0" }
    dir = target.fetch(:source_dir).call
    core = File.join(dir, "date_core.c")
    tmx = File.join(dir, "date_tmx.h")
    unless Digest::SHA256.file(core).hexdigest == target.fetch(:date_core_sha256)
      raise "Date #{version} date_core.c SHA256 mismatch"
    end
    unless Digest::SHA256.file(tmx).hexdigest == target.fetch(:date_tmx_sha256)
      raise "Date #{version} date_tmx.h SHA256 mismatch"
    end
    target.merge(version: version, source_dir: dir, date_core_path: core, date_tmx_path: tmx)
  end
end
