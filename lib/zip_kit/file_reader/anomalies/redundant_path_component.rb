# frozen_string_literal: true

# A filename with path components which do not lead anywhere, like "./a" or "a//b"
class ZipKit::FileReader::Anomaly::RedundantPathComponent < ZipKit::FileReader::Anomaly
  harmful!

  CURRENT_DIRECTORY_COMPONENT = %r{(?:\A|/)\.(?=/|\z)}
  private_constant :CURRENT_DIRECTORY_COMPONENT

  def self.problem_with(entry)
    name = entry.filename.b
    component = if name.include?("//")
      "an empty"
    elsif name.match?(CURRENT_DIRECTORY_COMPONENT)
      "a \".\""
    end
    return unless component

    "The filename #{quote(name)} has #{component} path component. The same file can be " \
      "spelled in several ways like this, which defeats checks for duplicate and forbidden paths."
  end
end
