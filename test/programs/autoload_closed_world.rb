module AutoDemo
  autoload :Worker, "./test/programs/multi/autoload_side_effect"
  autoload :PairA, "./test/programs/multi/autoload_shared"
  autoload :PairB, "./test/programs/multi/autoload_shared"
  autoload :NeverLoaded, "./test/programs/multi/does_not_exist"
end

puts "defined_never=#{defined?(AutoDemo::NeverLoaded).inspect}"
puts "const_defined_never=#{AutoDemo.const_defined?(:NeverLoaded)}"
puts "autoload_never=#{AutoDemo.autoload?(:NeverLoaded).inspect}"
puts "autoload_worker_before=#{AutoDemo.autoload?(:Worker).inspect}"
puts "before_worker"
puts AutoDemo::Worker.tag
puts AutoDemo::Worker.tag
puts "autoload_worker_after=#{AutoDemo.autoload?(:Worker).inspect}"
puts AutoDemo::PairA.id
puts AutoDemo::PairB.id
