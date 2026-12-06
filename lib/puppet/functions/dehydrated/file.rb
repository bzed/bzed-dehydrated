# frozen_string_literal: true

require 'base64'

# @summary Returns the content of a file, or `nil` when the file does not exist. Based on the Puppet `file` function.
Puppet::Functions.create_function(:'dehydrated::file') do
  # @param files The file to read. The path must be absolute.
  # @param more_files Optional other files to read. The function returns the content of the last file that exists.
  # @return [Optional[String]] The content of the last file that exists, or `nil`.
  dispatch :getfile do
    required_param 'String', :files
    optional_repeated_param 'String', :more_files
    return_type 'Optional[String]'
  end

  def getfile(files, *more_files)
    ret = nil
    files = [files] + more_files
    files.each do |file|
      raise(Puppet::ParseError, 'Files must be fully qualified') unless Puppet::Util.absolute_path?(file)
      next unless File.exist?(file)

      ret = File.read(file)
    end
    ret
  end
end
