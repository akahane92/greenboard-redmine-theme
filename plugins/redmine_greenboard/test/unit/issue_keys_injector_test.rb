# frozen_string_literal: true

require File.expand_path('../test_helper', File.dirname(__FILE__))

class GreenboardIssueKeysInjectorTest < ActiveSupport::TestCase
  def inject(body, kind)
    Object.new.extend(RedmineGreenboard::IssueKeysInjector).send(:gb_with_issue_keys, body, kind, '{"1":"A-1"}')
  end

  def test_html_page_gets_the_keys_before_the_body_end
    out = inject('<html><body><a href="/issues/1">x</a></body></html>', :html)
    assert_equal '<html><body><a href="/issues/1">x</a>' \
                 '<script type="application/json" class="gb-issue-keys">{"1":"A-1"}</script></body></html>', out
  end

  def test_html_fragment_gets_the_keys_at_the_end
    assert_equal '<tr></tr><script type="application/json" class="gb-issue-keys">{"1":"A-1"}</script>',
                 inject('<tr></tr>', :html)
  end

  def test_javascript_response_calls_the_theme
    assert_equal "x();\n;window.GB&&GB.addIssueKeys&&GB.addIssueKeys({\"1\":\"A-1\"});", inject('x();', :js)
  end
end
