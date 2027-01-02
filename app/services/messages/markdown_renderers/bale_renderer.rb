# Bale reads *bold*, _italic_ and [text](url) in every message. A marker only counts with a space (or
# the edge of a line) outside it, so each one is written as MARK and the spaces are added at the end.
class Messages::MarkdownRenderers::BaleRenderer < Messages::MarkdownRenderers::WhatsAppRenderer
  OPEN = "\uE010".freeze
  CLOSE = "\uE011".freeze

  def self.space_markers(text)
    text.gsub(/(?<=\S)#{OPEN}/o, ' ').gsub(/#{CLOSE}(?=\S)/o, ' ').delete(OPEN + CLOSE)
  end

  def strong(_node)
    emphasize('*')
  end

  def emph(_node)
    emphasize('_')
  end

  def header(_node)
    emphasize('*')
    cr
  end

  # A nested list must not change the numbering of the outer one.
  def list(node)
    outer = [@list_type, @list_item_number]
    super
    @list_type, @list_item_number = outer
  end

  def strikethrough(_node)
    out(:children)
  end

  # Backticks have another meaning in Bale.
  def code(node)
    out(node.string_content)
  end

  def link(node)
    label = plain_text(node)
    return out(node.url) if label.blank? || label == node.url

    out("[#{label}](#{node.url})")
  end

  def blockquote(_node)
    out(:children)
    cr
  end

  private

  # Of all descendants: markers inside a label are not described by Bale.
  def plain_text(node)
    node.each.map do |child|
      case child.type
      when :text, :code then child.string_content
      when :softbreak, :linebreak then ' '
      else plain_text(child)
      end
    end.join
  end

  # Bale does not describe nested markers, so only the outer one is written.
  def emphasize(marker)
    return out(:children) if @emphasized

    @emphasized = true
    out(OPEN, marker, :children, marker, CLOSE)
    @emphasized = false
  end
end
