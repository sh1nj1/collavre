# Run after permission_tree.rb on its dedicated PostgreSQL test database.
require "puma"
require "open3"

db = ActiveRecord::Base.connection
abort unless Rails.env.test? && db.current_database.end_with?("_test")
reader = User.find_by!(id: 2, email: "2@example.invalid")
abort unless Creative.where(parent_id: 1).count == 10_000
password = SecureRandom.hex
reader.update_columns(email_verified_at: Time.current, password_digest: BCrypt::Password.create(password))
client = ActionDispatch::Integration::Session.new(Rails.application)
client.post "/session", params: { email: reader.email, password: password }
abort unless client.response.redirect?
cookie = client.cookies.to_hash.map { |key, value| "#{key}=#{CGI.escape(value)}" }.join("; ")
server = Puma::Server.new(Rails.application, nil, min_threads: 3, max_threads: 3)
server.add_tcp_listener("127.0.0.1", 0)
server.run
begin
  script = <<~JS
    const http = require('node:http')
    const cookie = require('node:fs').readFileSync(0, 'utf8')
    function read(parent) {
      return new Promise((resolve, reject) => {
        const start = performance.now()
        const headers = {Cookie: cookie, 'X-Tree-Page': '1', Host: 'www.example.com'}
        http.get('http://127.0.0.1:#{server.connected_ports.first}/creatives/' + parent + '/children.json',
          {headers}, response => {
            let body = ''
            response.on('data', chunk => { body += chunk })
            response.on('end', () => {
              if (response.statusCode !== 200 || JSON.parse(body).creatives?.length !== 50) {
                return reject(new Error('Invalid page HTTP ' + response.statusCode))
              }
              resolve(performance.now() - start)
            })
          }).on('error', reject)
      })
    }
    async function run() {
      for (const [parent, clients] of [[2,1],[1,1],[1,200],[1,500]]) {
        await read(parent)
        const samples = []
        for (let i=0; i<(clients === 1 ? 20 : 1); i++) {
          samples.push(...await Promise.all(Array.from({length: clients}, () => read(parent))))
        }
        samples.sort((a,b) => a-b)
        console.log({parent,clients,p95_ms:samples[Math.ceil(samples.length * .95)-1]})
      }
    }
    run().catch(error => { console.error(error); process.exit(1) })
  JS
  output, status = Open3.capture2("node", "-e", script, stdin_data: cookie)
  puts output
  abort unless status.success?
ensure
  server.stop(true)
end
