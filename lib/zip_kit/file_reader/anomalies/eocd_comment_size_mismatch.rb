# frozen_string_literal: true

# The archive does not end where its end of central directory record says it does. Something got appended to the archive (padding,
# or the boundary of a multipart upload), the size of the comment is wrong, or the last bytes of the record are missing.
class ZipKit::FileReader::Anomaly::EOCDCommentSizeMismatch < ZipKit::FileReader::Anomaly
  # @param declared_comment_size[Integer, nil] nil if the record is cut short before the comment size
  # @param actual_comment_size[Integer] how many bytes there are after the record, negative if the record is cut short
  def self.detect(declared_comment_size:, actual_comment_size:, **)
    if actual_comment_size < 0
      yield new("The end of central directory record is missing its last #{-actual_comment_size} bytes")
    elsif declared_comment_size != actual_comment_size
      yield new("The archive comment should take #{declared_comment_size} bytes according to the end of central directory record, " \
        "but there are #{actual_comment_size} bytes after it")
    end
  end
end
