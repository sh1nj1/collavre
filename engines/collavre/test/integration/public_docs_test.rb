require "test_helper"

module Collavre
  class PublicDocsTest < ActionDispatch::IntegrationTest
    setup do
      SystemSetting.where(key: "creatives_login_required").destroy_all
      @template = block("Docs", kind: "template")
      @root = block("Guide", context_ids: [ @template.id ])
      @page = block("Start", @root)
      @leaf = block("<p>Intro</p>", @page)
      @section = block("Account", @page)
      @nested = block("Setup", @section)
      @body = block("<p>Click <strong>here</strong></p>", @nested)
      @last = block("Last", @root)
      publish(@root)
    end

    def block(description, parent = nil, **data)
      Creative.create!(user: users(:one), parent: parent, description: description, data: data)
    end

    def publish(row)
      perform_enqueued_jobs { CreativeShare.create!(creative: row, user: nil, permission: :read) }
    end

    def path(row)
      public_creative_path(public_id: row.ensure_public_id!, slug: row.public_slug.presence)
    end

    test "root lists L1 pages including leaves, without expanding their bodies" do
      get path(@root)
      assert_response :success
      assert_select ".directory a", count: 2
      assert_select ".entry details[data-action=loadCreativeTree]", count: 1
      assert_select ".directory a[href=?]", path(@last)
      assert_no_match "Click", response.body
      assert_select ".menu a.home[aria-current=page][href=?]", path(@root)
      assert_select "main footer, [data-action=copyPage]", count: 0
      get path(@last)
      assert_select ".menu a.home:not([aria-current])"
      assert_select ".page-tools[data-action=copyPage]", count: 1
      assert_select "main h1", "Last"
      assert_select ".toc", count: 0
    end

    test "only branches appear in the outline and deep links resolve to their L1 anchor" do
      get path(@body)
      assert_redirected_to "#{path(@page)}#c-#{@body.id}"
      get path(@page)
      assert_select "main h1", "Start"
      assert_select ".toc a", count: 2
      assert_select ".toc a[href=?]", "#c-#{@nested.id}", text: "Setup"
      assert_select "section#c-#{@leaf.id} p", "Intro"
      assert_select "section#c-#{@body.id} strong", "here"
      assert_select "footer a[href=?]", path(@last)
      assert_select "footer a[href=?]", path(@root)
    end

    test "a leaf page renders its whole description instead of the shortened label" do
      long = "Long paragraph " * 10
      @last.update!(description: "<h1>Last</h1><p>#{long}<a href='https://example.com/x'>link</a></p><img src='/x.png' alt='shot'>")
      get path(@last)
      assert_select "main h1", text: "Last", count: 1
      assert_select "main p", /#{long.strip}/
      assert_select "main a[href=?]", "https://example.com/x", "link"
      assert_select "main img[alt=shot]"
      @last.update!(description: "<p>One</p><p>Two</p>")
      get path(@last)
      assert_select "main p", count: 2
    end

    test "pages and sections with children keep content their label cannot carry" do
      long = "Detailed heading " * 10
      @page.update!(description: "<p>#{long}</p>")
      @section.update!(description: "<p>Account <a href='https://example.com/y'>docs</a></p>")
      get path(@page)
      assert_select "main p", long.strip
      assert_select "section#c-#{@section.id} a[href=?]", "https://example.com/y", "docs"
      assert_select "section#c-#{@nested.id} h3", "Setup"
      assert_select ".toc a[href=?]", "#c-#{@section.id}", "Account docs"
    end

    test "task states, videos and merged cells survive while other inputs are removed" do
      @last.update!(content_type_input: "markdown", markdown_source: "- [x] Done\n- [ ] Todo")
      get path(@last)
      assert_select "main li input[type=checkbox][disabled]", count: 2
      assert_select "main li input[checked]", count: 1
      assert_select "main li:has(input[checked])", /Done/
      @last.update!(content_type_input: "html", description: "<video controls src='/clip.mp4' poster='/clip.png'></video><table><tr><td colspan='2'>Wide</td></tr></table>")
      get path(@last)
      assert_select "main video[controls][src='/clip.mp4'][poster='/clip.png']"
      assert_select "main td[colspan='2']", "Wide"
      publish(@template)
      @template.update!(description: "<pre><code>&lt;main&gt;{{ current.label }}&lt;input type='password'&gt;&lt;input type='checkbox'&gt;&lt;input type='checkbox' disabled onclick='bad()'&gt;&lt;/main&gt;</code></pre>")
      get path(@last)
      assert_select "main input", count: 1
      assert_select "main input[type=checkbox][disabled]:not([onclick])", count: 1
    end

    test "a single checkbox or video is not reduced to its label" do
      @last.update!(description: "<p><input type='checkbox' disabled checked> Shipped</p>")
      get path(@last)
      assert_select "main p input[checked]"
      @last.update!(description: "<p>Demo</p><video src='/clip.mp4'></video>")
      get path(@last)
      assert_select "main video[src='/clip.mp4']"
    end

    test "denied and archived rows do not appear or create headings" do
      @nested.update!(archived_at: Time.current)
      denied = block("Hidden", @section)
      CreativeShare.create!(creative: denied, user: nil, permission: :no_access)
      get path(@page)
      assert_select ".toc", count: 0
      assert_no_match(/Hidden|Click/, response.body)
    end

    test "disabled and nearest Default contexts retain normal public rendering" do
      @page.update!(data: { disabled_context_ids: [ @template.id ] })
      get path(@page)
      assert_select "#creatives"
      other = block("Default", kind: "template")
      @page.update!(data: { context_ids: [ other.id ] })
      get path(@page)
      assert_select "#creatives"
    end

    test "custom Liquid requires public source, strips active markup and falls back on errors" do
      @template.update!(description: "<pre><code>&lt;main onclick='bad()'&gt;{{ current.label | escape }}&lt;script&gt;&lt;/script&gt;&lt;/main&gt;</code></pre>")
      get path(@page)
      assert_select "#creatives"
      publish(@template)
      get path(@page)
      assert_select "main", "Start"
      assert_select "main[onclick],main script", count: 0
      @template.update!(description: "<pre>{% include 'bad' %}</pre>")
      get path(@page)
      assert_select "#creatives"
    end
  end
end
