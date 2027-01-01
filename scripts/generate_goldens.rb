#!/usr/bin/env ruby
# frozen_string_literal: true

# Generates the Ruby-tier goldens the fontist-rs kernel tests and the
# fontist-py face tests replay: weights_for, manifest locate selection and
# install planning.
#
# Usage (from a fontist gem checkout with its bundle installed):
#
#   FONTIST_REPO=/path/to/fontist bundle exec ruby \
#     /path/to/fontist-py/scripts/generate_goldens.rb > tests/goldens/decisions.json
#
# The fixture font files are resolved under the fontist gem's
# spec/examples/fonts (copied to fontist-py's tests/fixtures/fonts). Paths in
# the goldens use the @fixture: token so both repositories replay the same
# decisions against their own copies of the files.

require "json"
require "tmpdir"
require "fileutils"
require "pathname"

ENV["FONTIST_PATH"] ||= File.join(Dir.mktmpdir("fontist-goldens"), "fontist")
# An empty Formulas directory satisfies the boot-time repo check without
# cloning fontist/formulas (goldens feed the decisions explicitly).
FileUtils.mkdir_p(File.join(ENV["FONTIST_PATH"], "versions", "v5", "formulas",
                            "Formulas"))
# The Ruby tier is the reference implementation the goldens capture; the
# in-gem native extension is a mirror of it and may trail this checkout.
ENV["FONTIST_PURE_RUBY"] = "1"

require "rspec/mocks/standalone"
require "fontist"

FONTIST_REPO = ENV.fetch("FONTIST_REPO", Dir.pwd)
FIXTURE_DIR = File.join(FONTIST_REPO, "spec", "examples", "fonts")
TOKEN = "@fixture:"

include RSpec::Mocks::ExampleMethods

def fixture(path)
  File.join(FIXTURE_DIR, path)
end

def tokenize(path)
  return path unless path.is_a?(String)

  prefix = FIXTURE_DIR + File::SEPARATOR
  path.start_with?(prefix) ? TOKEN + path.delete_prefix(prefix) : path
end

def entry(hash)
  {
    "path" => fixture(hash.fetch("path").delete_prefix(TOKEN)),
    "full_name" => hash["full_name"],
    "family_name" => hash["family_name"],
    "type" => hash["type"],
    "preferred_family_name" => hash["preferred_family_name"],
    "preferred_subfamily_name" => hash["preferred_subfamily_name"],
    "collection_index" => hash["collection_index"],
    "variable_font" => hash.fetch("variable_font", false),
  }.compact
end

def indexed(attrs)
  Fontist::SystemIndexFont.new(
    path: attrs["path"],
    full_name: attrs["full_name"],
    family_name: attrs["family_name"],
    preferred_family_name: attrs["preferred_family_name"],
    preferred_subfamily_name: attrs["preferred_subfamily_name"],
    subfamily: attrs["type"],
    collection_index: attrs["collection_index"],
    format: nil,
    variable_font: attrs["variable_font"],
  )
end

def index_find(located, font, style = nil)
  selected = located.select do |e|
    e.family_name.to_s.casecmp?(font.to_s) &&
      (style.nil? || e.type.to_s.casecmp?(style.to_s))
  end
  selected = selected.uniq { |e| [e.path, e.collection_index] }
  selected.empty? ? nil : selected
end

def typographic_family_cuts(located, font, style = nil)
  located.select do |e|
    e.preferred_family_name.to_s.casecmp?(font.to_s) &&
      (style.nil? || e.type.to_s.casecmp?(style.to_s))
  end
end

def sibling_family_cuts(located, font, style = nil)
  prefix = "#{font} ".downcase
  located.select do |e|
    down = e.family_name.to_s.downcase
    suffix = down.start_with?(prefix) ? down[prefix.length..] : nil
    Fontist::Weights.pure_weight_name?(suffix) &&
      (style.nil? || e.type.to_s.casecmp?(style.to_s))
  end
end

def with_located(located)
  allow(Fontist::SystemFont).to receive(:find_styles) do |font, style = nil|
    index_find(located, font, style)
  end
  allow(Fontist::SystemFont).to receive(:typographic_family_cuts) do |font, style = nil|
    typographic_family_cuts(located, font, style)
  end
  allow(Fontist::SystemFont).to receive(:sibling_family_cuts) do |font, style = nil|
    sibling_family_cuts(located, font, style)
  end
  # Manifest.from_hash wraps its work in the index read-only mode, which
  # builds a missing index collection. Empty scans keep that off the host's
  # real font directories.
  allow(Fontist::SystemFont).to receive(:load_system_font_paths).and_return([])
  allow(Fontist::SystemFont).to receive(:system_font_paths).and_return([])
  allow(Fontist::SystemFont).to receive(:fontist_font_paths).and_return([])
  allow_any_instance_of(Fontist::Indexes::UserIndex).to receive(:font_paths)
    .and_return([])
end

def declared_yaml(declared)
  return nil if declared.nil? || declared.empty?

  families = declared.group_by { |family, _type, _weight| family }
  yaml = +"---\nname: golden\nschema_version: 5\nfonts:\n"
  families.each do |family, rows|
    yaml << "- name: #{family}\n  styles:\n"
    rows.each do |_family, type, weight|
      yaml << "  - family_name: #{family}\n    type: #{type}\n    weight: #{weight}\n"
    end
  end
  yaml
end

def declared_formula(yaml)
  yaml && Fontist::Formula.from_yaml(yaml)
end

def weights_case(c)
  located = c.fetch("located").map { |attrs| indexed(entry(attrs)) }
  yaml = declared_yaml(c["declared"])
  formula = declared_formula(yaml)
  allow(Fontist::Formula).to receive(:find_by_key_or_name).and_return(formula)
  with_located(located)
  result = Fontist::Font.weights_for(c.fetch("family"))
  expected = result.map do |cut|
    {
      "family" => cut[:family],
      "style" => cut[:style],
      "path" => tokenize(cut[:path]),
      "weight" => cut[:weight],
    }
  end
  {
    "name" => c.fetch("name"),
    "family" => c.fetch("family"),
    "located" => c.fetch("located"),
    "declared" => c["declared"] || [],
    "formula_yaml" => yaml,
    "expected" => expected,
  }
end

def manifest_case(c)
  located = c.fetch("located").map { |attrs| indexed(entry(attrs)) }
  with_located(located)
  manifest = Fontist::Manifest.from_hash(c.fetch("manifest"),
                                          locations: c.fetch("locations", true))
  expected = {}
  manifest.fonts.each do |font|
    styles = Array(font.styles).map do |style|
      {
        "type" => style.type,
        "full_name" => style.full_name,
        "weight" => style.weight,
        "paths" => Array(style.paths).map { |path| tokenize(path) },
      }
    end
    expected[font.name] = styles
  end
  {
    "name" => c.fetch("name"),
    "manifest" => c.fetch("manifest"),
    "located" => c.fetch("located"),
    "locations" => c.fetch("locations", true),
    "expected" => expected,
  }
rescue Fontist::Errors::MissingFontError, Fontist::Errors::GeneralError => e
  {
    "name" => c.fetch("name"),
    "manifest" => c.fetch("manifest"),
    "located" => c.fetch("located"),
    "locations" => c.fetch("locations", true),
    "error" => e.class.name.split("::").last,
  }
end

Fontist.interactive = false
Fontist.auto_overwrite = true
Fontist.ui.level = :error

SOURCE_SANS = <<~YAML
  name: source_sans_3
  schema_version: 5
  resources:
    ttf_static:
      source: google
      family: Source Sans 3
      files:
      - https://fonts.gstatic.com/s/sourcesans3/v1/regular.ttf
      - https://fonts.gstatic.com/s/sourcesans3/v1/semibold.ttf
      format: ttf
  fonts:
  - name: Source Sans 3
    styles:
    - family_name: Source Sans 3
      type: Regular
      font: SourceSans3-Regular.ttf
      source_font: regular.ttf
      formats: [ttf]
      weight: 400
      source_resource: ttf_static
  - name: Source Sans 3 SemiBold
    styles:
    - family_name: Source Sans 3 SemiBold
      type: Regular
      font: SourceSans3-SemiBold.ttf
      source_font: semibold.ttf
      formats: [ttf]
      weight: 600
      source_resource: ttf_static
YAML

WORK_SANS = <<~YAML
  name: work_sans
  schema_version: 5
  resources:
    ttf_static:
      source: google
      family: Work Sans
      files:
      - https://example.invalid/work/regular.ttf
      - https://example.invalid/work/bold.ttf
      format: ttf
    ttf_variable:
      source: google
      family: Work Sans
      files:
      - https://example.invalid/work/WorkSans[wght].ttf
      urls:
      - https://example.invalid/work/WorkSans[wght].ttf
      format: ttf
      variable_axes: [wght]
  fonts:
  - name: Work Sans
    styles:
    - family_name: Work Sans
      type: Regular
      font: WorkSans-Regular.ttf
      source_font: regular.ttf
      formats: [ttf]
      source_resource: ttf_static
    - family_name: Work Sans
      type: Bold
      font: WorkSans-Bold.ttf
      source_font: bold.ttf
      formats: [ttf]
      source_resource: ttf_static
    - family_name: Work Sans
      type: Regular
      font: WorkSans[wght].ttf
      source_font: WorkSans[wght].ttf
      formats: [ttf]
      variable_font: true
      variable_axes: [wght]
      source_resource: ttf_variable
YAML

NOTO_EXT = <<~YAML
  name: noto_sans_ext
  schema_version: 5
  resources:
    noto:
      source: google
      family: Noto Sans Condensed
      files:
      - https://example.invalid/condensed.ttf
      - https://example.invalid/condensed-light.ttf
      urls:
      - https://example.invalid/condensed.ttf
      - https://example.invalid/condensed-light.ttf
      format: ttf
  fonts:
  - name: Noto Sans Condensed
    styles:
    - family_name: Noto Sans Condensed
      type: Regular
      font: NotoSans-Condensed.ttf
      source_font: condensed.ttf
      formats: [ttf]
      source_resource: noto
  - name: Noto Sans Condensed Light
    styles:
    - family_name: Noto Sans Condensed Light
      type: Regular
      font: NotoSans-CondensedLight.ttf
      source_font: condensed-light.ttf
      formats: [ttf]
      source_resource: noto
YAML

NOTO_PLAIN = <<~YAML
  name: noto_sans
  schema_version: 5
  resources:
    noto:
      source: google
      family: Noto Sans
      files:
      - https://example.invalid/plain.ttf
      - https://example.invalid/plain-condensed-light.ttf
      urls:
      - https://example.invalid/plain.ttf
      - https://example.invalid/plain-condensed-light.ttf
      format: ttf
  fonts:
  - name: Noto Sans
    styles:
    - family_name: Noto Sans
      type: Regular
      font: NotoSans-Regular.ttf
      source_font: plain.ttf
      formats: [ttf]
      source_resource: noto
  - name: Noto Sans Condensed Light
    styles:
    - family_name: Noto Sans Condensed Light
      type: Regular
      font: NotoSans-CondensedLight.ttf
      source_font: plain-condensed-light.ttf
      formats: [ttf]
      source_resource: noto
YAML

INTER_NAMED = <<~YAML
  name: inter
  schema_version: 5
  resources:
    res:
      source: google
      family: Inter
      files:
      - https://example.invalid/inter/a.ttf
      - https://example.invalid/inter/b.ttf
      - https://example.invalid/inter/c.ttf
      format: ttf
  fonts:
  - name: Inter
    styles:
    - family_name: Inter
      type: Regular
      font: Inter-Regular.ttf
      source_font: a.ttf
      formats: [ttf]
      weight: 400
      source_resource: res
  - name: Inter Bold
    styles:
    - family_name: Inter Bold
      type: Regular
      font: Inter-Bold.ttf
      source_font: b.ttf
      formats: [ttf]
      weight: 700
      source_resource: res
  - name: InterVariable
    styles:
    - family_name: InterVariable
      type: Regular
      font: InterVariable.ttf
      source_font: c.ttf
      formats: [ttf]
      weight: 700
      source_resource: res
YAML

PLAN_CASES = [
  { "name" => "named_instance_styles_satisfy_requested_weights",
    "formula_yaml" => SOURCE_SANS, "family" => "Source Sans 3",
    "weights" => [400, 600], "present_weights" => [] },
  { "name" => "named_instance_only_missing_weight",
    "formula_yaml" => SOURCE_SANS, "family" => "Source Sans 3",
    "weights" => [400, 600], "present_weights" => [400] },
  { "name" => "unreachable_weight_is_reported",
    "formula_yaml" => SOURCE_SANS, "family" => "Source Sans 3",
    "weights" => [650], "present_weights" => [] },
  { "name" => "variable_file_instanced_for_missing_weight",
    "formula_yaml" => WORK_SANS, "family" => "Work Sans",
    "weights" => [600], "present_weights" => [] },
  { "name" => "variable_file_instanced_at_each_requested_weight",
    "formula_yaml" => WORK_SANS, "family" => "Work Sans",
    "weights" => [400, 600], "present_weights" => [] },
  { "name" => "width_combined_sibling_satisfies_weight",
    "formula_yaml" => NOTO_EXT, "family" => "Noto Sans Condensed",
    "weights" => [300], "present_weights" => [] },
  { "name" => "width_combined_compound_suffix_not_sibling",
    "formula_yaml" => NOTO_PLAIN, "family" => "Noto Sans",
    "weights" => [300], "present_weights" => [] },
  { "name" => "named_instance_requires_base_prefix_with_space",
    "formula_yaml" => INTER_NAMED, "family" => "Inter",
    "weights" => [700], "present_weights" => [] },
]

def numeric_plan(downloads, instances, warns)
  files = downloads
  instance_sources = instances.map(&:first)
  style_downloads = files.dup
  instance_sources.each do |source|
    idx = style_downloads.index(source)
    style_downloads.delete_at(idx) if idx
  end
  {
    "style_downloads" => style_downloads,
    "instances" => instances,
    "unreachable" => warns.filter_map do |message|
      match = message.match(/cannot reach weight ([0-9, ]+)/)
      match && match[1].split(",").map { |value| value.strip.to_i }
    end.flatten,
  }
end

def plan_install_run(yaml, family, weights, present_weights)
  root = Dir.mktmpdir("fontist-plan-run")
  fontist_dir = File.join(root, "fontist")
  fonts_dir = File.join(root, "fonts")
  formulas_dir = File.join(fontist_dir, "versions", "v5", "formulas", "Formulas")
  FileUtils.mkdir_p(formulas_dir)
  FileUtils.mkdir_p(fonts_dir)
  key = yaml[/^name:\s*(\S+)/, 1]
  formula = Fontist::Formula.from_yaml(yaml)
  formula.path = File.join(formulas_dir, "#{key}.yml")

  RSpec::Mocks.setup
  begin
    allow(Fontist).to receive(:fontist_path).and_return(Pathname.new(fontist_dir))
    allow(Fontist).to receive(:fonts_path).and_return(Pathname.new(fonts_dir))
    Fontist::Context.forget! if defined?(Fontist::Context)
    Fontist::Global.reset! if defined?(Fontist::Global) && Fontist::Global.respond_to?(:reset!)
    Fontist::Config.reset if defined?(Fontist::Config) && Fontist::Config.respond_to?(:reset)
    allow(Fontist::SystemFont).to receive(:load_system_font_paths).and_return([])
    allow(Fontist::SystemFont).to receive(:system_font_paths).and_return([])
    allow(Fontist::SystemFont).to receive(:fontist_font_paths).and_return([])
    allow(Fontist::SystemFont).to receive(:find).and_return(nil)
    allow(Fontist::SystemFont).to receive(:find_styles).and_return(nil)
    allow(Fontist::SystemFont).to receive(:typographic_family_cuts).and_return([])
    allow(Fontist::SystemFont).to receive(:sibling_family_cuts).and_return([])
    allow_any_instance_of(Fontist::Indexes::UserIndex).to receive(:font_paths)
      .and_return([])
    allow(Fontist::Formula).to receive(:find_many).and_return([formula])
    allow(Fontist::Formula).to receive(:find_by_key_or_name).and_return(formula)

    unless present_weights.empty?
      present = present_weights.map do |weight|
        name = weight == 400 ? "present-400.otf" : "present-#{weight}.ttf"
        file = File.join(fonts_dir, key, name)
        FileUtils.mkdir_p(File.dirname(file))
        source = weight == 400 ? "overpass-regular.otf" : "Lato-Heavy.ttf"
        FileUtils.cp(File.join(FIXTURE_DIR, source), file)
        Fontist::SystemIndexFont.new(
          path: file, full_name: "Present #{weight}",
          family_name: family, subfamily: "Regular", format: "otf",
          variable_font: false, file_size: File.size(file),
          file_mtime: File.mtime(file).to_i,
        )
      end
      allow_any_instance_of(Fontist::Indexes::FontistIndex).to receive(:fonts)
        .and_return(present)
    end

    downloads = []
    allow(Fontist::Utils::Downloader).to receive(:download) do |url, *|
      name = File.basename(url.to_s)
      path = File.join(Dir.mktmpdir, name)
      ext = File.extname(name)
      source = ext == ".otf" ? "overpass-regular.otf" : "Lato-Heavy.ttf"
      FileUtils.cp(File.join(FIXTURE_DIR, source), path)
      downloads << name
      Struct.new(:path).new(path)
    end
    warns = []
    allow(Fontist.ui).to receive(:warn) { |message| warns << message }
    instances = []
    allow(Fontist::FontOperations::Instance).to receive(:call) do |source, cut, coordinates:|
      instances << [File.basename(source), coordinates]
      ext = File.extname(source)
      fixture = ext == ".otf" ? "overpass-regular.otf" : "Lato-Heavy.ttf"
      FileUtils.cp(File.join(FIXTURE_DIR, fixture), cut)
    end

    Fontist::Font.install(family, confirmation: "yes", weights: weights)
    numeric_plan(downloads, instances, warns)
  ensure
    RSpec::Mocks.teardown
    FileUtils.remove_entry(root)
  end
end

def style_basename(style)
  File.basename(style.source_font || style.font)
end

def style_descriptor(style, weight)
  {
    "family_name" => style.family_name,
    "type" => style.type,
    "font" => style.font,
    "source_font" => style.source_font,
    "weight" => weight,
  }
end

def matched_weight(family, style)
  return style.weight unless style.weight.nil?

  suffix = style.family_name.to_s.downcase.delete_prefix("#{family.downcase} ")
  Fontist::Weights.canonical_for(suffix)
end

def plan_case(c)
  yaml = c.fetch("formula_yaml")
  family = c.fetch("family")
  weights = c.fetch("weights")
  present = c.fetch("present_weights", [])
  formula = Fontist::Formula.from_yaml(yaml)
  styles = formula.all_fonts.flat_map(&:styles)
  variable_styles = styles.select(&:variable_font?)

  base = plan_install_run(yaml, family, [], present)
  got = plan_install_run(yaml, family, weights, present)

  extra = got["style_downloads"].dup
  base["style_downloads"].each do |name|
    idx = extra.index(name)
    extra.delete_at(idx) if idx
  end

  instance_sources = got["instances"].map(&:first)
  named_downloads = extra.dup
  instance_sources.each do |name|
    idx = named_downloads.index(name)
    named_downloads.delete_at(idx) if idx
  end

  used = []
  expected_styles = named_downloads.map do |name|
    style = styles.find do |candidate|
      !candidate.variable_font? && style_basename(candidate) == name &&
        !used.include?(candidate.object_id)
    end || styles.find { |candidate| !candidate.variable_font? && style_basename(candidate) == name }
    used << style.object_id if style
    style && style_descriptor(style, matched_weight(family, style))
  end.compact

  expected_instances = got["instances"].map do |source, coordinates|
    style = variable_styles.find { |candidate| style_basename(candidate) == source }
    next unless style

    style_descriptor(style, coordinates["wght"].to_i)
  end.compact

  {
    "name" => c.fetch("name"),
    "formula_yaml" => yaml,
    "family" => family,
    "weights" => weights,
    "present_weights" => present,
    "expected" => {
      "styles" => expected_styles,
      "instances" => expected_instances,
      "unreachable" => got["unreachable"],
    },
  }
end

def reg(path, type, family: "Inter", full: nil, preferred_family: nil,
        preferred_subfamily: nil, variable: false, collection_index: nil)
  {
    "path" => "#{TOKEN}#{path}",
    "full_name" => full || "#{family} #{type}",
    "family_name" => family,
    "type" => type,
    "preferred_family_name" => preferred_family,
    "preferred_subfamily_name" => preferred_subfamily,
    "variable_font" => variable,
    "collection_index" => collection_index,
  }.compact
end

WEIGHTS_CASES = [
  {
    "name" => "plain_static_reads_os2_weight",
    "family" => "Overpass",
    "located" => [reg("overpass-regular.otf", "Regular", family: "Overpass")],
    "declared" => [],
  },
  {
    "name" => "not_installed_is_empty",
    "family" => "No Such Family",
    "located" => [reg("overpass-regular.otf", "Regular", family: "Overpass")],
    "declared" => [],
  },
  {
    "name" => "declared_overrides_os2_and_canonical",
    "family" => "Overpass",
    "located" => [reg("overpass-regular.otf", "Regular", family: "Overpass")],
    "declared" => [["Overpass", "Regular", 350]],
  },
  {
    "name" => "canonical_fallback_when_file_is_unreadable",
    "family" => "Ghost",
    "located" => [reg("missing/Ghost-Bold.ttf", "Bold", family: "Ghost")],
    "declared" => [],
  },
  {
    "name" => "folded_named_instance_uses_typographic_subfamily_and_file_weight",
    "family" => "Nacelle",
    "located" => [
      reg("overpass-regular.otf", "Regular", family: "Nacelle",
                                             full: "Nacelle Regular"),
      reg("Lato-Heavy.ttf", "Regular", family: "Nacelle SemiBold",
                                       full: "Nacelle SemiBold",
                                       preferred_family: "Nacelle",
                                       preferred_subfamily: "SemiBold"),
    ],
    "declared" => [["Nacelle", "Regular", 400], ["Nacelle SemiBold", "Regular", 600]],
  },
  {
    "name" => "folded_cut_ignores_declared_and_reads_file_weight",
    "family" => "Nacelle",
    "located" => [
      reg("Lato-Heavy.ttf", "Regular", family: "Nacelle Heavy",
                                       preferred_family: "Nacelle",
                                       preferred_subfamily: "Heavy"),
    ],
    "declared" => [["Nacelle Heavy", "Regular", 900]],
  },
  {
    "name" => "variable_file_is_not_a_cut",
    "family" => "Overpass",
    "located" => [
      reg("overpass-regular.otf", "Regular", family: "Overpass"),
      reg("overpass-mono-regular.otf", "Regular", family: "Overpass",
                                               variable: true),
    ],
    "declared" => [],
  },
  {
    "name" => "typographic_family_cuts_join_the_request",
    "family" => "Source Sans 3",
    "located" => [
      reg("overpass-regular.otf", "Regular", family: "Source Sans 3",
                                             preferred_family: "Source Sans 3",
                                             preferred_subfamily: "Regular"),
      reg("Lato-Heavy.ttf", "Regular", family: "Source Sans 3 SemiBold",
                                       preferred_family: "Source Sans 3",
                                       preferred_subfamily: "SemiBold"),
    ],
    "declared" => [["Source Sans 3 SemiBold", "Regular", 600]],
  },
  {
    "name" => "sibling_width_combined_cut_joins_by_pure_weight_suffix",
    "family" => "Noto Sans Condensed",
    "located" => [
      reg("NotoSansOriya.ttc", "Regular", family: "Noto Sans Condensed Bold",
                                          preferred_family: "Noto Sans",
                                          preferred_subfamily: "Condensed Bold",
                                          collection_index: 1),
    ],
    "declared" => [],
  },
  {
    "name" => "sibling_compound_suffix_does_not_join",
    "family" => "Noto Sans",
    "located" => [
      reg("NotoSansOriya.ttc", "Regular", family: "Noto Sans Condensed Light",
                                          preferred_family: "Noto Sans Condensed",
                                          preferred_subfamily: "Light",
                                          collection_index: 1),
    ],
    "declared" => [],
  },
  {
    "name" => "typographic_cut_with_compound_label_joins",
    "family" => "Noto Sans",
    "located" => [
      reg("NotoSansOriya.ttc", "Regular", family: "Noto Sans Condensed Light",
                                          preferred_family: "Noto Sans",
                                          preferred_subfamily: "Condensed Light",
                                          collection_index: 1),
    ],
    "declared" => [],
  },
  {
    "name" => "collection_faces_carry_their_own_weight",
    "family" => "Noto Sans Oriya",
    "located" => [
      reg("NotoSansOriya.ttc", "Regular", family: "Noto Sans Oriya",
                                          collection_index: 0),
      reg("NotoSansOriya.ttc", "Bold", family: "Noto Sans Oriya",
                                       collection_index: 1),
    ],
    "declared" => [],
  },
  {
    "name" => "duplicate_path_and_face_reported_once",
    "family" => "Overpass",
    "located" => [
      reg("overpass-regular.otf", "Regular", family: "Overpass"),
      reg("overpass-regular.otf", "Regular", family: "Overpass"),
    ],
    "declared" => [],
  },
]

MANIFEST_CASES = [
  {
    "name" => "static_cut_preferred_over_variable_and_first_path_wins",
    "manifest" => { "Inter" => nil },
    "located" => [
      reg("overpass-regular.otf", "Regular"),
      reg("overpass-mono-regular.otf", "Regular", variable: true),
      reg("overpass-mono-regular.otf", "Regular"),
    ],
  },
  {
    "name" => "variable_file_stands_in_only_for_label_without_static",
    "manifest" => { "Inter" => nil },
    "located" => [
      reg("overpass-regular.otf", "Regular"),
      reg("Lato-Heavy.ttf", "Italic", variable: true),
      reg("overpass-mono-regular.otf", "Regular", variable: true),
    ],
  },
  {
    "name" => "folded_named_instance_cut_under_its_own_label",
    "manifest" => { "Inter" => nil },
    "located" => [
      reg("Lato-Heavy.ttf", "Regular", family: "Inter Heavy",
                                       full: "Inter Heavy",
                                       preferred_family: "Inter",
                                       preferred_subfamily: "Heavy"),
    ],
  },
  {
    "name" => "variable_request_prefers_the_variable_file",
    "manifest" => { "Inter" => { "variable" => true } },
    "located" => [
      reg("overpass-regular.otf", "Regular"),
      reg("overpass-mono-regular.otf", "Regular", variable: true),
    ],
  },
  {
    "name" => "variable_axes_request_prefers_variable_file",
    "manifest" => { "Inter" => { "variable_axes" => ["wght"] } },
    "located" => [
      reg("overpass-regular.otf", "Regular"),
      reg("overpass-mono-regular.otf", "Regular", variable: true),
    ],
  },
  {
    "name" => "prefer_variable_request_prefers_variable_file",
    "manifest" => { "Inter" => { "prefer_variable" => true } },
    "located" => [
      reg("overpass-regular.otf", "Regular"),
      reg("overpass-mono-regular.otf", "Regular", variable: true),
    ],
  },
  {
    "name" => "all_variants_passes_every_file_through",
    "manifest" => { "Inter" => { "all_variants" => true } },
    "located" => [
      reg("overpass-regular.otf", "Regular"),
      reg("overpass-mono-regular.otf", "Regular", variable: true),
    ],
  },
  {
    "name" => "variable_weight_differs_from_static_keeps_static_label",
    "manifest" => { "Inter" => nil },
    "located" => [
      reg("overpass-regular.otf", "Regular"),
      reg("Lato-Heavy.ttf", "Regular", variable: true),
    ],
  },
  {
    "name" => "named_styles_return_cuts_in_requested_order",
    "manifest" => { "Inter" => ["Bold", "Regular"] },
    "located" => [
      reg("overpass-regular.otf", "Regular"),
      reg("Lato-Heavy.ttf", "Bold"),
    ],
  },
  {
    "name" => "collection_faces_keep_their_own_weight_and_path",
    "manifest" => { "Noto Sans Oriya" => nil },
    "located" => [
      reg("NotoSansOriya.ttc", "Regular", family: "Noto Sans Oriya",
                                          collection_index: 0),
      reg("NotoSansOriya.ttc", "Bold", family: "Noto Sans Oriya",
                                       collection_index: 1),
    ],
  },
  {
    "name" => "sibling_width_combined_cut_joins_the_locate",
    "manifest" => { "Noto Sans Condensed" => nil },
    "located" => [
      reg("Lato-Heavy.ttf", "Regular", family: "Noto Sans Condensed Light",
                                       preferred_family: "Noto Sans",
                                       preferred_subfamily: "Condensed Light"),
    ],
  },
  {
    "name" => "missing_font_raises_with_locations",
    "manifest" => { "Nope" => nil },
    "located" => [reg("overpass-regular.otf", "Regular", family: "Overpass")],
    "locations" => true,
  },
  {
    "name" => "missing_font_without_locations_is_empty",
    "manifest" => { "Nope" => nil },
    "located" => [reg("overpass-regular.otf", "Regular", family: "Overpass")],
    "locations" => false,
  },
  {
    "name" => "first_static_cut_wins_between_duplicate_paths",
    "manifest" => { "Inter" => nil },
    "located" => [
      reg("overpass-regular.otf", "Regular", full: "Inter Regular First"),
      reg("overpass-mono-regular.otf", "Regular", full: "Inter Regular Second"),
    ],
  },
]

FORMULA_FIXTURES = Dir[
  File.expand_path("../tests/fixtures/formulas/*.yml", __dir__)
].sort

def formula_metadata_case(path)
  yaml = File.read(path)
  {
    "name" => File.basename(path, ".yml"),
    "formula_yaml" => yaml,
    "expected" => Fontist::Formula.from_yaml(yaml).metadata.to_hash,
  }
end

def run
  results = { "weights_for" => [], "manifest_locate" => [], "plan_install" => [] }
  WEIGHTS_CASES.each do |c|
    RSpec::Mocks.setup
    begin
      results["weights_for"] << weights_case(c)
    ensure
      RSpec::Mocks.teardown
    end
  end
  MANIFEST_CASES.each do |c|
    RSpec::Mocks.setup
    begin
      results["manifest_locate"] << manifest_case(c)
    ensure
      RSpec::Mocks.teardown
    end
  end
  PLAN_CASES.each do |c|
    results["plan_install"] << plan_case(c)
  end
  results["formula_metadata"] = FORMULA_FIXTURES.map do |path|
    formula_metadata_case(path)
  end
  results["fontist_version"] = Fontist::VERSION
  puts JSON.pretty_generate(results)
end

run
