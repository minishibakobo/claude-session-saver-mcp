require "digest"
require "fileutils"
require "json"
require "open3"
require "rbconfig"

# .picoruby (PicoRuby と server の gem) を、入力が変わった時だけ作り直す。
# 入力は中身の指紋で比べる。file の時刻は見ない。
#
# build した binary は指紋を名前にして cache に置く。同じ指紋の server は、別の repo や clone でも
# それを使い、同じ物を2度 build しない。
class Runtime
  # C の compiler と build の script が読む環境変数。
  BUILD_ENVIRONMENT = %w[
    CC CXX AR LD CFLAGS CXXFLAGS CPPFLAGS LDFLAGS CPATH C_INCLUDE_PATH LIBRARY_PATH PKG_CONFIG_PATH
    SDKROOT MACOSX_DEPLOYMENT_TARGET PICORB_DEBUG PICORB_NO_LIBC_ALLOC SPINEL
  ].freeze

  # picoruby は server を動かし、mrbc は server の code の構文を確かめる。
  PROGRAMS = %w[picoruby mrbc].freeze

  attr_reader :directory

  def initialize(root, environment: ENV.to_h, output: $stdout, runner: nil)
    @root = root
    @environment = environment
    @output = output
    @runner = runner || ->(variables, *command) { system(variables, *command, chdir: root, exception: true) }
    @directory = File.join(root, ".picoruby")
    @cache = File.join(environment["XDG_CACHE_HOME"] || File.join(Dir.home, ".cache"), "picoruby-mcp-server")
  end

  def prepare
    build unless current?("build", build_inputs)
    install_gems unless current?("gems", gem_inputs)
  end

  def build_inputs = { "files" => digests("picoruby/Gemfile", "picoruby/Gemfile.lock", "picoruby/runtime.rb"), **tools }

  def gem_inputs = { "build" => fingerprint(build_inputs), "files" => digests("Gemfile", "Gemfile.lock") }

  def fingerprint(inputs) = Digest::SHA256.hexdigest(JSON.generate(inputs))

  def cached(program) = File.join(@cache, fingerprint(build_inputs), program)

  private

  def build
    start("build", build_inputs)
    variables = { "BUNDLE_GEMFILE" => File.join(@root, "picoruby/Gemfile") }
    @runner.call(variables, "bundle", "install")
    if PROGRAMS.all? { usable?(cached(it)) }
      @output.puts("PicoRuby: #{File.dirname(cached("picoruby"))}")
    else
      @output.puts("PicoRuby: build")
      @runner.call(variables, "bundle", "picoruby", "build")
      PROGRAMS.each { keep(it) }
    end
    @runner.call(variables.merge("PICORUBY" => cached("picoruby")), "bundle", "picoruby", "install", @directory)
    FileUtils.cp(cached("mrbc"), File.join(@directory, "bin/mrbc"), preserve: true)
    finish("build", build_inputs)
  end

  def install_gems
    start("gems", gem_inputs)
    # .picoruby/bin/bundle は PATH の ruby で動くので、PicoRuby を名指しする。
    @runner.call({ "BUNDLE_GEMFILE" => File.join(@root, "Gemfile") }, File.join(@directory, "bin/ruby"), File.join(@directory, "bin/bundle"), "install")
    finish("gems", gem_inputs)
  end

  # 途中で止まった物を次に使わないよう、記録は始める前に消し、終わってから書く。
  def start(name, inputs)
    before = recorded(name)
    changed = before ? inputs.keys.reject { before[it] == JSON.parse(JSON.generate(inputs[it])) } : ["no record"]
    @output.puts("#{name}: #{changed.join(", ")}")
    FileUtils.rm_f(record(name))
  end

  def finish(name, inputs) = File.write(record(name), JSON.pretty_generate(inputs))

  def current?(name, inputs) = recorded(name) == JSON.parse(JSON.generate(inputs))

  def recorded(name)
    JSON.parse(File.read(record(name)))
  rescue Errno::ENOENT, JSON::ParserError
    nil
  end

  def record(name) = File.join(@directory, "#{name}.json")

  def keep(program)
    path = cached(program)
    FileUtils.mkdir_p(File.dirname(path))
    temporary = "#{path}.#{Process.pid}"
    FileUtils.cp(File.join(@root, "picoruby/.bundle/picoruby/src/build/host/bin", program), temporary, preserve: true)
    File.write("#{path}.sha256", Digest::SHA256.file(temporary).hexdigest)
    File.rename(temporary, path)
  end

  def usable?(path)
    File.file?(path) && File.file?("#{path}.sha256") && Digest::SHA256.file(path).hexdigest == File.read("#{path}.sha256")
  end

  def tools
    @tools ||= {
      "ruby" => [RUBY_DESCRIPTION, RbConfig::CONFIG.fetch("prefix")],
      "compilers" => [@environment["CC"] || "gcc", @environment["CXX"] || "g++", "cc", @environment["AR"] || "ar", @environment["LD"] || "ld"].map { version(it) },
      "libraries" => %w[openssl libffi].map { [it, capture("pkg-config", "--modversion", "--cflags", "--libs", it)] },
      "environment" => @environment.slice(*BUILD_ENVIRONMENT)
    }
  end

  def digests(*paths) = paths.to_h { [it, Digest::SHA256.file(File.join(@root, it)).hexdigest] }

  def version(command)
    path = capture("sh", "-c", "command -v -- \"$1\"", "sh", command.split.first)
    [command, path, capture(*command.split, "--version")]
  end

  # 文面が言語の設定で変わらないよう、locale を決めて聞く。
  def capture(*command)
    output, = Open3.capture2e({ **@environment.slice("PATH", *BUILD_ENVIRONMENT), "LC_ALL" => "C" }, *command)
    output.force_encoding("UTF-8").scrub
  rescue Errno::ENOENT
    nil
  end
end
