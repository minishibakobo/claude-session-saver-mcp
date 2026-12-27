require "json"
require "open3"
require "tmpdir"
require_relative "fake_model"

# scripts/start_mcp.sh を、repo の写しと偽の model で、repo の外から起動する。db は写しの中に作られる。
module StartedServer
  ROOT = File.expand_path("..", __dir__)
  LINKS = %w[Gemfile Gemfile.lock lib exe vendor .bundle .picoruby chiebukuro_mcp.gemspec].freeze

  module_function

  def request(method, params = {}, id: 1) = { jsonrpc: "2.0", id: id, method: method, params: params }

  def tool(name, arguments) = request("tools/call", { name: name, arguments: arguments })

  # repo の写しを作り、prepare に directory を渡して準備させ、起動の command を yield する。
  def in_copy(prepare = nil, built: true)
    Dir.mktmpdir do |directory|
      Dir.mkdir(File.join(directory, "db"))
      Dir.mkdir(File.join(directory, "scripts"))
      LINKS.each { |name| File.symlink(File.join(ROOT, name), File.join(directory, name)) if File.exist?(File.join(ROOT, name)) && (built || name != ".picoruby") }
      Dir.children(File.join(ROOT, "scripts")).each { |name| File.symlink(File.join(ROOT, "scripts", name), File.join(directory, "scripts", name)) }
      FakeModel.install(File.join(directory, "cache/picoruby-mcp-server/models"))
      prepare&.call(directory)
      environment = { "XDG_CACHE_HOME" => File.join(directory, "cache"), "HOME" => directory, "RUBYOPT" => nil, "BUNDLE_GEMFILE" => nil }
      yield environment, ["/bin/bash", File.join(directory, "scripts/start_mcp.sh")]
    end
  end

  # requests をまとめて送り、[応答, stderr, 終了の状態] を返す。
  def converse(requests, built: true, &prepare)
    in_copy(prepare, built: built) do |environment, command|
      output, errors, status = Open3.capture3(environment, *command, stdin_data: requests.map { |item| "#{JSON.generate(item)}\n" }.join, chdir: "/")
      [output.force_encoding("UTF-8").lines.map { |line| JSON.parse(line) }, errors, status]
    end
  end
end
