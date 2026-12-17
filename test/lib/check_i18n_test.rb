require "test_helper"
require "open3"

class CheckI18nTest < ActiveSupport::TestCase
  test "repository translation keys match across locales" do
    output, status = Open3.capture2e(RbConfig.ruby, "script/check-i18n.rb", chdir: Rails.root)
    assert status.success?, output
  end

  test "compares host and engine files including bare filenames and plural messages" do
    Dir.mktmpdir do |root|
      host = File.join(root, "config/locales")
      engine = File.join(root, "engines/example/config/locales/nested")
      FileUtils.mkdir_p([ host, engine ])
      File.write("#{host}/en.yml", "en:\n  datepicker: Date\n")
      File.write("#{engine}/ui.ko.yml", "ko:\n  count: 개수\n  label: 이름\n")
      File.write("#{engine}/ui.en.yml", "en:\n  count:\n    one: Item\n    other: Items\n")

      output, status = Open3.capture2(RbConfig.ruby, Rails.root.join("script/check-i18n.rb").to_s, chdir: root)
      assert_not status.success?
      assert_includes output, "  - datepicker"
      assert_includes output, "  - label"
      assert_includes output, "1 missing in ko, 1 missing in en"
    end
  end
end
