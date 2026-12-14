# Explicit provider profile, not a version-name substitution or header fallback.
require 'json'
require 'digest'
require 'fiddle'
module HMACProvider
  def self.environment_guard
    forbidden = ENV.keys.select { |k| (k.start_with?('DYLD_','OPENSSL_') || %w(CPATH C_INCLUDE_PATH LIBRARY_PATH).include?(k)) && !ENV[k].to_s.empty? }
    raise "native config/loader override unsupported: #{forbidden.join(',')}" unless forbidden.empty?
  end
  def self.headers(include_dir)
    Dir[File.join(include_dir,'openssl','**','*.h')].sort.to_h do |p|
      [p.delete_prefix(include_dir + '/'),Digest::SHA256.file(p).hexdigest]
    end
  end
  def self.file_state(path)
    { 'path'=>path,'exists'=>File.file?(path),'sha256'=>File.file?(path) ? Digest::SHA256.file(path).hexdigest : nil }
  end
  def self.capture(library,include_dir)
    environment_guard
    library,include_dir = [library,include_dir].map { File.realpath(_1) }
    lib = Fiddle.dlopen(library)
    call = ->(name,args,result) { Fiddle::Function.new(lib[name],args,result,need_gvl: true) }
    number = call.call('OpenSSL_version_num',[],Fiddle::TYPE_SIZE_T).call
    version = call.call('OpenSSL_version',[Fiddle::TYPE_INT],Fiddle::TYPE_VOIDP)
    info = call.call('OPENSSL_info',[Fiddle::TYPE_INT],Fiddle::TYPE_VOIDP)
    # OpenSSL3 public OPENSSL_INFO_* enum values, checked by component getters.
    config_dir = info.call(1001).to_s
    raise 'provider config directory missing' if config_dir.empty?
    { 'library'=>library,'library_sha256'=>Digest::SHA256.file(library).hexdigest,
      'include'=>include_dir,'headers'=>headers(include_dir),'number'=>number,
      'version'=>version.call(0).to_s,'config_dir'=>config_dir,
      'config'=>file_state(File.join(config_dir,'openssl.cnf')),
      'role'=>'explicit_same_library_headers_default_config_NO_silent_provider_substitution' }
  end
  def self.verify(profile)
    environment_guard
    raise 'provider changed' unless Digest::SHA256.file(profile.fetch('library')).hexdigest == profile.fetch('library_sha256')
    raise 'provider headers changed' unless headers(profile.fetch('include')) == profile.fetch('headers')
    raise 'provider config changed' unless file_state(profile.fetch('config').fetch('path')) == profile.fetch('config')
    raise 'empty provider header closure' if profile.fetch('headers').empty?
    profile
  end
  def self.load(path)
    verify(JSON.parse(File.read(path)))
  end
  def self.admit_runtime(profile,component)
    verify(profile)
    # Deliberate preload handles a sealed provider with a relative Mach-O ID.
    # Never rewrite/copy the provider or search for a similarly named dylib.
    provider = Fiddle.dlopen(profile.fetch('library'))
    lib = Fiddle.dlopen(component)
    get = ->(name,result) { Fiddle::Function.new(lib[name],[],result,need_gvl: true).call }
    raise 'component provider/header mismatch' unless get.call('hc_header_number',Fiddle::TYPE_SIZE_T) == profile.fetch('number') &&
      get.call('hc_provider_number',Fiddle::TYPE_SIZE_T) == profile.fetch('number')
    raise 'component provider binding identity mismatch' unless get.call('hc_provider_identity',Fiddle::TYPE_VOIDP).to_i == provider['OpenSSL_version_num']
    raise 'component config directory mismatch' unless get.call('hc_config_dir',Fiddle::TYPE_VOIDP).to_s == profile.fetch('config_dir')
    [provider,lib]
  end
end
if $PROGRAM_NAME == __FILE__
  require_relative '../visibility/contract'
  VisibilityContract.assert_lock
  File.write(ARGV.fetch(2),JSON.pretty_generate(HMACProvider.capture(ARGV.fetch(0),ARGV.fetch(1))))
end
