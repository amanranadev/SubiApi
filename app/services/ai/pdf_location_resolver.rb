require "pdf-reader"
require "hexapdf"

module Ai
  class PdfLocationResolver
    def initialize(pdf_path_or_file, canonical_text)
      @pdf_path = resolve_pdf_path(pdf_path_or_file)
      @canonical_text = canonical_text
      @page_words = {}
      @page_dimensions = {}
      load_pdf_coordinates
    end

    def resolve_quote_to_location(quote, context_before: nil, context_after: nil, occurrence_index: 0)
      return nil if quote.nil? || quote.strip.empty?

      normalized_quote = normalize_for_matching(quote)
      normalized_canonical = normalize_for_matching(@canonical_text)

      positions = find_all_occurrences(normalized_canonical, normalized_quote)
      return nil if positions.empty? || occurrence_index >= positions.length

      char_start = positions[occurrence_index]
      char_end = char_start + quote.length

      resolve_char_range_to_location(char_start, char_end)
    end

    def resolve_char_range_to_location(char_start, char_end)
      return nil if char_start.nil? || char_end.nil?

      quote = @canonical_text[char_start...char_end]
      return nil if quote.nil? || quote.strip.empty?

      page = estimate_page_from_position(char_start)
      return nil unless page

      context_before = extract_context(char_start, :before, window: 80)
      context_after = extract_context(char_end, :after, window: 80)

      anchor = {
        page: page,
        quote: quote.strip,
        context_before: context_before,
        context_after: context_after,
        char_range: [ char_start, char_end ],
        anchor_id: generate_anchor_id(page, char_start)
      }

      rects = find_bounding_boxes_for_range(char_start, char_end, page)
      anchor[:rects] = rects if rects.any?

      anchor[:source] = determine_source(page)
      anchor
    end

    def get_page_words(page_number)
      @page_words[page_number] || []
    end

    def get_page_dimensions(page_number)
      @page_dimensions[page_number] || { width: 612, height: 792 }
    end

    private

    def resolve_pdf_path(pdf_path_or_file)
      return nil if pdf_path_or_file.nil?

      if pdf_path_or_file.is_a?(String)
        return pdf_path_or_file if File.exist?(pdf_path_or_file)
      elsif pdf_path_or_file.respond_to?(:path) && File.exist?(pdf_path_or_file.path)
        return pdf_path_or_file.path
      end

      # Handle ActiveStorage attachments
      if pdf_path_or_file.is_a?(ActiveStorage::Attached::One)
        if pdf_path_or_file.attached?
          temp_file = Tempfile.new([ "pdf_location", ".pdf" ])
          temp_file.binmode
          temp_file.write(pdf_path_or_file.download)
          temp_file.rewind
          @temp_file = temp_file
          return temp_file.path
        else
          return nil
        end
      end

      # Handle file-like objects with read method
      if pdf_path_or_file.respond_to?(:read)
        temp_file = Tempfile.new([ "pdf_location", ".pdf" ])
        temp_file.binmode
        pdf_path_or_file.rewind if pdf_path_or_file.respond_to?(:rewind)
        temp_file.write(pdf_path_or_file.read)
        temp_file.rewind
        @temp_file = temp_file
        return temp_file.path
      end

      raise ArgumentError, "Cannot resolve PDF path from #{pdf_path_or_file.class}"
    end

    def load_pdf_coordinates
      return unless @pdf_path && File.exist?(@pdf_path)

      begin
        reader = PDF::Reader.new(@pdf_path)
        reader.pages.each_with_index do |page, index|
          page_num = index + 1
          extract_page_words(page, page_num)
          extract_page_dimensions(page, page_num)
        end
      rescue => e
        Rails.logger.warn("PdfLocationResolver: Failed to load PDF coordinates: #{e.message}")
      ensure
        @temp_file&.close
        @temp_file&.unlink
      end
    end

    def extract_page_words(page, page_number)
      words = []

      begin
        text_content = page.text
        return if text_content.nil? || text_content.strip.empty?

        mediabox = page.attributes[:MediaBox] || [ 0, 0, 612, 792 ]
        page_height = (mediabox[3] - mediabox[1]).abs
        page_width = (mediabox[2] - mediabox[0]).abs

        if page.respond_to?(:text_objects)
          page.text_objects.each do |text_object|
            x = text_object.x
            y = text_object.y
            width = text_object.width
            height = text_object.font_size || 12
            text = text_object.text

            words << {
              text: text,
              x0: x,
              y0: page_height - y - height,
              x1: x + width,
              y1: page_height - y,
              page: page_number
            }
          end
        end
      rescue => e
        Rails.logger.debug("PdfLocationResolver: Could not extract word boxes from page #{page_number}: #{e.message}")
      end

      @page_words[page_number] = words
    end

    def extract_page_dimensions(page, page_number)
      begin
        mediabox = page.attributes[:MediaBox] || [ 0, 0, 612, 792 ]
        width = (mediabox[2] - mediabox[0]).abs
        height = (mediabox[3] - mediabox[1]).abs

        @page_dimensions[page_number] = { width: width, height: height }
      rescue => e
        Rails.logger.debug("PdfLocationResolver: Could not extract dimensions from page #{page_number}: #{e.message}")
        @page_dimensions[page_number] = { width: 612, height: 792 }
      end
    end

    def find_bounding_boxes_for_range(char_start, char_end, page)
      return [] unless @page_words[page]&.any?

      quote = @canonical_text[char_start...char_end]
      return [] if quote.nil? || quote.strip.empty?

      normalized_quote = normalize_for_matching(quote)
      page_text = @canonical_text[estimate_page_start(page)...estimate_page_end(page)]
      return [] if page_text.nil?

      normalized_page_text = normalize_for_matching(page_text)
      page_offset = estimate_page_start(page)

      positions = find_all_occurrences(normalized_page_text, normalized_quote)
      return [] if positions.empty?

      relative_start = positions.first
      relative_end = relative_start + quote.length

      words_in_range = find_words_in_char_range(relative_start, relative_end, page)
      return [] if words_in_range.empty?

      rects = union_word_boxes(words_in_range, page)
      normalize_rects(rects, page)
    end

    def find_words_in_char_range(char_start, char_end, page)
      words = @page_words[page] || []
      return [] if words.empty?

      page_text_start = estimate_page_start(page)
      page_text = @canonical_text[page_text_start...estimate_page_end(page)] || ""

      words.select do |word|
        word_text = word[:text]
        next false if word_text.nil? || word_text.strip.empty?

        word_pos_in_page = find_word_position_in_text(page_text, word_text)
        next false unless word_pos_in_page

        word_start = word_pos_in_page
        word_end = word_start + word_text.length

        word_start < char_end && word_end > char_start
      end
    end

    def find_word_position_in_text(text, word)
      normalized_text = normalize_for_matching(text)
      normalized_word = normalize_for_matching(word)
      pos = normalized_text.index(normalized_word)
      pos
    end

    def union_word_boxes(words, page)
      return [] if words.empty?

      dims = get_page_dimensions(page)
      x0 = words.map { |w| w[:x0] }.min
      y0 = words.map { |w| w[:y0] }.min
      x1 = words.map { |w| w[:x1] }.max
      y1 = words.map { |w| w[:y1] }.max

      [ {
        x: x0 / dims[:width].to_f,
        y: 1.0 - (y1 / dims[:height].to_f),
        w: (x1 - x0) / dims[:width].to_f,
        h: (y1 - y0) / dims[:height].to_f
      } ]
    end

    def normalize_rects(rects, page)
      dims = get_page_dimensions(page)
      rects.map do |rect|
        {
          x: [ 0.0, [ 1.0, rect[:x] ].min ].max,
          y: [ 0.0, [ 1.0, rect[:y] ].min ].max,
          w: [ 0.0, [ 1.0, rect[:w] ].min ].max,
          h: [ 0.0, [ 1.0, rect[:h] ].min ].max
        }
      end
    end

    def estimate_page_from_position(position)
      return 1 if position.nil? || position <= 0

      chars_per_page = @canonical_text.length / [ @page_dimensions.keys.length, 1 ].max
      page = (position / chars_per_page.to_f).ceil
      [ 1, [ page, @page_dimensions.keys.length ].min ].max
    end

    def estimate_page_start(page_number)
      chars_per_page = @canonical_text.length / [ @page_dimensions.keys.length, 1 ].max
      (page_number - 1) * chars_per_page
    end

    def estimate_page_end(page_number)
      chars_per_page = @canonical_text.length / [ @page_dimensions.keys.length, 1 ].max
      [ page_number * chars_per_page, @canonical_text.length ].min
    end

    def find_all_occurrences(text, pattern)
      positions = []
      start = 0
      while (pos = text.index(pattern, start))
        positions << pos
        start = pos + 1
      end
      positions
    end

    def normalize_for_matching(text)
      return "" if text.nil?
      text.downcase.gsub(/\s+/, " ").strip
    end

    def extract_context(position, direction, window: 80)
      if direction == :before
        start = [ position - window, 0 ].max
        @canonical_text[start...position].strip
      else
        end_pos = [ position + window, @canonical_text.length ].min
        @canonical_text[position...end_pos].strip
      end
    end

    def generate_anchor_id(page, char_start)
      "ev_#{page}_#{char_start.to_s.rjust(5, '0')}"
    end

    def determine_source(page)
      @page_words[page]&.any? ? "pdf_text" : "ocr"
    end
  end
end
