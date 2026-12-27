require_relative "picoruby/runtime"

RUBY_ON_PICORUBY = [".picoruby/bin/ruby", "-rbundler/setup", "-Ilib", "-Itest"].freeze
PICORUBY_CODE = Dir.glob("{exe/*,{lib,scripts,test}/**/*.rb}", base: __dir__).freeze
LINT = { "BUNDLE_GEMFILE" => File.expand_path("picoruby/lint/Gemfile", __dir__) }.freeze
# rake が渡す CRuby 用の設定を PicoRuby に渡さない。
CLEAN = %w[RUBYOPT RUBYLIB GEM_HOME GEM_PATH BUNDLE_GEMFILE BUNDLE_BIN_PATH].to_h { [it, nil] }.freeze

desc "PicoRuby と gem を .picoruby に用意する (入力が変わった時だけ作る)"
task :runtime do
  Runtime.new(__dir__).prepare
end

desc "embedding の model を取っておく (無くても、最初に使う時に取る)"
task model: :runtime do
  sh CLEAN, *RUBY_ON_PICORUBY, "-rembedder", "-e", "Embedder.new.fetch"
end

namespace :test do
  # CRuby で動く code (Rakefile と picoruby/) の誤り。
  task :static do
    sh(LINT, "bundle check >/dev/null 2>&1 || bundle install", verbose: false)
    sh LINT, "bundle", "exec", "rubocop"
  end

  # PicoRuby で動く code の構文。
  task compile: "^runtime" do
    sh ".picoruby/bin/mrbc", "-c", *PICORUBY_CODE, out: File::NULL
  end

  task behavior: :compile do
    sh CLEAN, *RUBY_ON_PICORUBY, *Dir.glob("test/test_*.rb", base: __dir__).sort.map { |file| "-r./#{file}" }, "-e", ""
  end

  desc "本物の model を取り、CRuby で動かした答えと比べる"
  task model: "^runtime" do
    sh CLEAN, *RUBY_ON_PICORUBY, "test/model_check.rb"
  end
end

desc "静的検査の後、PicoRuby で test を回す"
task test: %w[test:static test:behavior]

task default: :test
