# Declaration acceptance after actual unchanged Init_date_core, never an empty adapter.
# The native effect gate must separately prove its earlier Rational/permanent roots.
raise "date first require" unless require("date")
raise "date native identity" if require("date_core")
raise "Date ancestry" unless Date.superclass == Object
raise "DateTime ancestry" unless DateTime.superclass == Date
raise "Date error ancestry" unless Date::Error.superclass == ArgumentError
raise "Date Comparable" unless Date.ancestors.include?(Comparable)
raise "Date version" unless Date::VERSION == "3.5.1"
raise "month table length" unless Date::MONTHNAMES.length == 13
raise "month table nil" unless Date::MONTHNAMES[0].nil?
raise "month table bytes" unless Date::MONTHNAMES[1] == "January" && Date::MONTHNAMES[12] == "December"
raise "month table frozen" unless Date::MONTHNAMES.frozen?
raise "month string frozen" unless Date::MONTHNAMES[1].frozen?
raise "month string encoding" unless Date::MONTHNAMES[1].encoding == Encoding::US_ASCII
raise "day table" unless Date::DAYNAMES.length == 7 && Date::DAYNAMES[0] == "Sunday" && Date::DAYNAMES[6] == "Saturday"
raise "day table frozen" unless Date::DAYNAMES.frozen?
raise "reform constants" unless Date::ITALY == 2299161 && Date::ENGLAND == 2361222
raise "Julian infinity" unless Date::JULIAN.infinite? == 1
raise "Gregorian infinity" unless Date::GREGORIAN.infinite? == -1
raise "Time declaration" unless Time.instance_methods(false).include?(:to_date)
GC.start
raise "month table after GC" unless Date::MONTHNAMES[1] == "January" && Date::MONTHNAMES.frozen?
puts "Date original initialization declarations: 20 checks ok"
