require 'rails_helper'

RSpec.describe Messages::MarkdownRenderers::BaleRenderer do
  def render(content)
    Messages::MarkdownRendererService.new(content, 'Channel::Bale').render
  end

  it 'writes the markers Bale reads' do
    expect(render('a **bold** and *italic* b')).to eq('a *bold* and _italic_ b')
  end

  it 'puts a space outside a marker that touches other text' do
    expect(render('«**مهم**»: بله')).to eq('« *مهم* »: بله')
  end

  it 'writes only the outer of nested markers' do
    expect(render('***both***')).to match(/\A([*_])both\1\z/)
  end

  it 'keeps links, and a bare URL as it is' do
    expect(render('[پنل](https://a.example/x)')).to eq('[پنل](https://a.example/x)')
    expect(render('[**Reset** password](https://a.example)')).to eq('[Reset password](https://a.example)')
    expect(render('[https://a.example](https://a.example)')).to eq('https://a.example')
  end

  it 'ends a heading at the blank line, and sees a list after one' do
    expect(render("# راهنما\n\nمتن **مهم** اینجا")).to eq("*راهنما*\n\nمتن *مهم* اینجا")
    expect(render("مقدمه:\n\n* یک\n* دو")).to eq("مقدمه:\n\n- یک\n- دو")
  end

  it 'keeps the numbers around a nested list' do
    expect(render("1. a\n   - x\n2. b")).to match(/\A1\. a\n\s*- x\n+2\. b\z/)
  end

  it 'keeps line breaks, lists and plain text' do
    expect(render("one\ntwo\n\nthree")).to eq("one\ntwo\n\nthree")
    expect(render("- a\n- b")).to eq("- a\n- b")
    expect(render('~~old~~ `code`')).to eq('old code')
  end
end
