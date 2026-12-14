# Consumer-only execution guard; does not import producer gem/version pins.
module DateInit360Execution
  def self.assert_lease
    pid = ENV.fetch("INDUS_HEAVY_OWNER_PID")
    owner = File.read(File.join(ENV.fetch("INDUS_HEAVY_LOCK"), "owner"))
    raise "heavy lock owner mismatch" unless owner.include?("pid=#{pid} ")
    Process.kill(0, Integer(pid, 10))
  end
end
