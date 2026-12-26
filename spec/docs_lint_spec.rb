require 'spec_helper'
require 'json'
require 'yaml'
require 'date'

RSpec.describe 'docs/ lint' do
  let(:root) { File.expand_path('..', __dir__) }
  let(:docs_dir) { File.join(root, 'docs') }
  let(:schema) { JSON.parse(File.read(File.join(docs_dir, 'front-matter-schema.json'))) }

  def excluded_from_frontmatter?(rel)
    return true if %w[docs/index.md docs/log.md docs/philosophy/form.md].include?(rel)
    return true if rel.start_with?('docs/meta/templates/')
    return true if rel.start_with?('docs/log.d/') && rel != 'docs/log.d/README.md'
    return true if rel.start_with?('docs/index.d/') && rel != 'docs/index.d/README.md'

    rel.include?('/results/') || rel.include?('/data/')
  end

  def excluded_from_index?(rel)
    excluded_from_frontmatter?(rel) || rel.start_with?('docs/work/notes/')
  end

  def doc_files
    Dir.glob(File.join(docs_dir, '**', '*.md')).map { |p| p.delete_prefix("#{root}/") }
  end

  def parse_frontmatter(path)
    content = File.read(path)
    return [nil, 'missing YAML frontmatter'] unless content.start_with?("---\n")

    parts = content.split(/^---\s*$/, 3)
    return [nil, 'unclosed YAML frontmatter'] if parts.size < 3

    data = YAML.safe_load(parts[1], permitted_classes: [Date, Time])
    return [nil, 'frontmatter is not a YAML mapping'] unless data.is_a?(Hash)

    normalized = data.transform_values { |v| v.is_a?(Date) || v.is_a?(Time) ? v.strftime('%Y-%m-%d') : v }
    [normalized, nil]
  rescue Psych::SyntaxError => e
    [nil, "YAML syntax error: #{e.message}"]
  end

  def validate_property(key, value, prop_schema)
    errors = []
    expected_type = prop_schema['type']

    case expected_type
    when 'string'
      return ["#{key} must be a string"] unless value.is_a?(String)

      errors << "#{key} must not be empty" if prop_schema['minLength'] && value.length < prop_schema['minLength']
      errors << "#{key} (#{value.inspect}) does not match #{prop_schema['pattern']}" if prop_schema['pattern'] && !value.match?(Regexp.new(prop_schema['pattern']))
    when 'boolean'
      errors << "#{key} must be a boolean" unless [true, false].include?(value)
    when 'array'
      return ["#{key} must be an array"] unless value.is_a?(Array)

      errors << "#{key} items must all be strings" if prop_schema.dig('items', 'type') == 'string' && !value.all?(String)
    end

    errors << "#{key} (#{value.inspect}) must be one of #{prop_schema['enum'].join(', ')}" if prop_schema['enum'] && !prop_schema['enum'].include?(value)

    errors
  end

  def validate_against_schema(data)
    errors = []
    properties = schema.fetch('properties', {})

    if schema['additionalProperties'] == false
      unknown = data.keys - properties.keys
      errors << "unknown keys: #{unknown.join(', ')}" unless unknown.empty?
    end

    Array(schema['required']).each do |req|
      errors << "missing required key: #{req}" unless data.key?(req)
    end

    if schema['anyOf']&.none? { |branch| Array(branch['required']).all? { |req| data.key?(req) } }
      branches = schema['anyOf'].map { |b| Array(b['required']).join('+') }.join(' or ')
      errors << "must satisfy one of: #{branches}"
    end

    data.each do |key, value|
      next unless properties.key?(key)

      errors.concat(validate_property(key, value, properties[key]))
    end

    errors
  end

  def index_links
    files = [File.join(docs_dir, 'index.md')]
    files.concat(
      Dir.glob(File.join(docs_dir, 'index.d', '*.md'))
         .reject { |p| File.basename(p) == 'README.md' }
    )

    files.flat_map do |file|
      File.readlines(file).reject { |line| line.start_with?('!remove ') }.flat_map do |line|
        line.scan(/\]\(([^)]+\.md)\)/).flatten.map { |p| p.start_with?('docs/') ? p : "docs/#{p}" }
      end
    end.uniq
  end

  # Every agent session loads AGENTS.md whole; move detail into docs/ instead of raising this.
  it 'keeps AGENTS.md within 8 KB' do
    expect(File.size(File.join(root, 'AGENTS.md'))).to be <= 8192
  end

  it 'validates frontmatter of all docs against docs/front-matter-schema.json' do
    failures = doc_files.reject { |rel| excluded_from_frontmatter?(rel) }.filter_map do |rel|
      data, parse_error = parse_frontmatter(File.join(root, rel))
      if parse_error
        "#{rel}: #{parse_error}"
      else
        errors = validate_against_schema(data)
        "#{rel}: #{errors.join('; ')}" unless errors.empty?
      end
    end

    expect(failures).to be_empty
  end

  it 'indexes all docs in docs/index.md (or docs/index.d/) without broken links' do
    links = index_links
    broken = links.reject { |rel| File.file?(File.join(root, rel)) }
    orphans = doc_files.reject { |rel| excluded_from_index?(rel) } - links

    expect(broken).to be_empty, "Broken links in docs/index.md: #{broken.join(', ')}"
    expect(orphans).to be_empty, "Orphaned docs missing from docs/index.md: #{orphans.join(', ')}"
  end

  it 'has no broken relative markdown links inside docs/' do
    checked = doc_files.reject { |rel| rel.start_with?('docs/meta/templates/', 'docs/index.d/') }
    broken = checked.flat_map do |rel|
      in_fence = false
      File.readlines(File.join(root, rel)).each_with_index.flat_map do |line, idx|
        if line.strip.start_with?('```')
          in_fence = !in_fence
          next []
        end
        next [] if in_fence

        line.scan(/\]\(([^)#]+\.md)(?:#[^)]*)?\)/).flatten.filter_map do |target|
          next if target.start_with?('http://', 'https://')

          resolved = File.expand_path(target, File.dirname(File.join(root, rel)))
          "#{rel}:#{idx + 1} -> #{target}" unless File.file?(resolved)
        end
      end
    end

    expect(broken).to be_empty, "Broken internal doc links:\n#{broken.join("\n")}"
  end

  it 'documents every CLI option from lib/neutraliser/cli.rb in README.md' do
    readme = File.read(File.join(root, 'README.md'))
    cli_source = File.read(File.join(root, 'lib/neutraliser/cli.rb'))
    options = cli_source.scan(/^\s*(?:class_)?option\s+:([a-z0-9_]+)/).flatten.uniq
    missing = options.reject { |opt| readme.include?("--#{opt.tr('_', '-')}") }

    expect(missing).to be_empty, "CLI options missing from README.md: #{missing.map { |o| "--#{o.tr('_', '-')}" }.join(', ')}"
  end
end
