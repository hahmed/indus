module DeprecatedFamily
  class Base
    class Old < Base
    end
    class Current < Base
    end
    deprecate_constant :Old
  end
end
puts DeprecatedFamily::Base::Current.name
p DeprecatedFamily::Base.const_defined?(:Old)
p DeprecatedFamily::Base.constants.sort
GC.start
puts DeprecatedFamily::Base::Current.superclass.name
