# frozen_string_literal: true

# Unit tests for main.rb.
# Run with: ruby test/test_main.rb

require 'coverage'
Coverage.start(lines: true)

require 'rspec/autorun'
require 'open3'
require 'stringio'
require 'tmpdir'
require 'rbconfig'

MAIN_RB = File.expand_path('../main.rb', __dir__)
require MAIN_RB

# Prints one line per example, grouped by describe/context, plus a summary.
class ReadableFormatter
  RSpec::Core::Formatters.register self, :example_group_started, :example_group_finished,
                                   :example_passed, :example_failed, :example_pending,
                                   :dump_failures, :dump_summary

  def initialize(output)
    @output = output
    @depth = 0
  end

  def example_group_started(notification)
    @output.puts if @depth.zero?
    @output.puts "#{indent}#{notification.group.description}"
    @depth += 1
  end

  def example_group_finished(_notification)
    @depth -= 1
  end

  def example_passed(notification)
    @output.puts "#{indent}[PASS] #{notification.example.description}"
  end

  def example_failed(notification)
    @output.puts "#{indent}[FAIL] #{notification.example.description}"
  end

  def example_pending(notification)
    @output.puts "#{indent}[SKIP] #{notification.example.description}"
  end

  def dump_failures(notification)
    return if notification.failed_examples.empty?

    @output.puts "\nFailures:"
    notification.failed_examples.each_with_index do |example, index|
      @output.puts "\n  #{index + 1}) #{example.full_description}"
      @output.puts "     #{example.exception.class}: #{example.exception.message}".gsub("\n", "\n     ")
      location = example.exception.backtrace&.find { |l| l.include?(__dir__) || l.include?(MAIN_RB) }
      @output.puts "     # #{location}" if location
    end
  end

  def dump_summary(summary)
    @output.puts "\n#{summary.example_count} examples, #{summary.failure_count} failures, " \
                 "#{summary.pending_count} pending (#{summary.formatted_duration})"
  end

  private

  def indent
    '  ' * @depth
  end
end

RSpec.configure do |config|
  config.formatter = ReadableFormatter
  config.color = false
end

FakeStatus = Struct.new(:ok) do
  def success?
    ok
  end

  def exitstatus
    ok ? 0 : 1
  end
end

# Replaces Open3.popen3 so no real command is executed.
# Returns an array that collects every command passed to popen3.
def stub_popen3(stdout: '', stderr: '', success: true)
  commands = []
  allow(Open3).to receive(:popen3) do |command, &block|
    commands << command
    wait_thr = double('wait_thr', value: FakeStatus.new(success))
    block.call(StringIO.new, StringIO.new(stdout), StringIO.new(stderr), wait_thr)
  end
  commands
end

BUILD_FILES = ['build.gradle', 'build.gradle.kts'].freeze
SETTINGS_FILES = ['settings.gradle', 'settings.gradle.kts'].freeze

SIGNING_REPORT = <<~OUT
  > Task :app:signingReport
  Variant: debug
  Config: debug
  Variant: release
  Config: none
  Variant: debugAndroidTest
  Config: debug
  Variant: debugUnitTest
  Config: none
OUT

RSpec.describe 'main.rb' do
  around do |example|
    saved_env = ENV.to_h
    example.run
  ensure
    ENV.replace(saved_env)
  end

  let(:tmpdir) { Dir.mktmpdir }
  after { FileUtils.rm_rf(tmpdir) }

  def write_file(relative_path, content = '')
    path = File.join(tmpdir, relative_path)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, content)
    path
  end

  describe '#get_env_variable' do
    it 'returns the value when the variable is set' do
      ENV['AC_TEST_KEY'] = 'value'
      expect(get_env_variable('AC_TEST_KEY')).to eq('value')
    end

    it 'returns nil when the variable is missing' do
      ENV.delete('AC_TEST_KEY')
      expect(get_env_variable('AC_TEST_KEY')).to be_nil
    end

    it 'returns nil when the variable is empty' do
      ENV['AC_TEST_KEY'] = ''
      expect(get_env_variable('AC_TEST_KEY')).to be_nil
    end
  end

  describe '#get_build_gradle_path' do
    it 'returns the build.gradle path when it exists' do
      path = write_file('app/build.gradle')
      expect(get_build_gradle_path(File.join(tmpdir, 'app'), BUILD_FILES)).to eq(path)
    end

    it 'falls back to build.gradle.kts' do
      path = write_file('app/build.gradle.kts')
      expect(get_build_gradle_path(File.join(tmpdir, 'app'), BUILD_FILES)).to eq(path)
    end

    it 'returns nil when no build file exists' do
      expect(get_build_gradle_path(File.join(tmpdir, 'app'), BUILD_FILES)).to be_nil
    end

    it 'returns nil for an empty build file list' do
      write_file('app/build.gradle')
      expect(get_build_gradle_path(File.join(tmpdir, 'app'), [])).to be_nil
    end
  end

  describe '#is_application_module' do
    it 'returns true for a module applying com.android.application' do
      write_file('app/build.gradle', "plugins {\n    id 'com.android.application'\n}\n")
      expect(is_application_module(File.join(tmpdir, 'app'), BUILD_FILES)).to be(true)
    end

    it 'returns false for a library module' do
      write_file('lib/build.gradle.kts', "plugins {\n    id(\"com.android.library\")\n}\n")
      expect(is_application_module(File.join(tmpdir, 'lib'), BUILD_FILES)).to be(false)
    end

    it 'returns false for an empty build file' do
      write_file('app/build.gradle')
      expect(is_application_module(File.join(tmpdir, 'app'), BUILD_FILES)).to be(false)
    end

    it 'returns false when the module has no build file' do
      expect(is_application_module(File.join(tmpdir, 'missing'), BUILD_FILES)).to be(false)
    end
  end

  describe '#get_settings_gradle_path' do
    it 'returns the settings.gradle path when it exists' do
      path = write_file('settings.gradle')
      expect(get_settings_gradle_path(tmpdir, SETTINGS_FILES)).to eq(path)
    end

    it 'falls back to settings.gradle.kts' do
      path = write_file('settings.gradle.kts')
      expect(get_settings_gradle_path(tmpdir, SETTINGS_FILES)).to eq(path)
    end

    it 'returns nil when no settings file exists' do
      expect(get_settings_gradle_path(tmpdir, SETTINGS_FILES)).to be_nil
    end

    it 'returns nil for an empty settings file list' do
      write_file('settings.gradle')
      expect(get_settings_gradle_path(tmpdir, [])).to be_nil
    end
  end

  describe '#find_projects_root_path' do
    it 'returns the directory of every settings file in the tree' do
      write_file('settings.gradle')
      write_file('android/settings.gradle.kts')
      write_file('android/app/build.gradle')
      expect(find_projects_root_path(tmpdir, SETTINGS_FILES))
        .to contain_exactly(tmpdir, File.join(tmpdir, 'android'))
    end

    it 'returns an empty list when there is no settings file' do
      write_file('app/build.gradle')
      expect(find_projects_root_path(tmpdir, SETTINGS_FILES)).to eq([])
    end

    it 'raises when the repository path does not exist' do
      expect { find_projects_root_path(File.join(tmpdir, 'missing'), SETTINGS_FILES) }
        .to raise_error(Errno::ENOENT)
    end
  end

  describe '#extract_modules' do
    it 'yields only application modules listed in settings.gradle' do
      write_file('settings.gradle', "rootProject.name = 'Sample'\ninclude ':app', ':lib'\n")
      write_file('app/build.gradle', "apply plugin: 'com.android.application'\n")
      write_file('lib/build.gradle', "apply plugin: 'com.android.library'\n")
      modules = []
      extract_modules(tmpdir, SETTINGS_FILES, BUILD_FILES) { |m| modules << m }
      expect(modules).to eq(['app'])
    end

    it 'supports double quotes and nested module paths in settings.gradle.kts' do
      write_file('settings.gradle.kts', "include(\":feature:app\")\n")
      write_file('feature/app/build.gradle.kts', "plugins { id(\"com.android.application\") }\n")
      modules = []
      extract_modules(tmpdir, SETTINGS_FILES, BUILD_FILES) { |m| modules << m }
      expect(modules).to eq(['featureapp'])
    end

    it 'yields nothing for an empty settings file' do
      write_file('settings.gradle')
      modules = []
      extract_modules(tmpdir, SETTINGS_FILES, BUILD_FILES) { |m| modules << m }
      expect(modules).to eq([])
    end

    it 'raises when no settings file exists' do
      expect { extract_modules(tmpdir, SETTINGS_FILES, BUILD_FILES) { |_m| nil } }
        .to raise_error(RuntimeError, /settings.gradle or settings.gradle.kts  file not found/)
    end
  end

  describe '#runCommand' do
    it 'passes the composed command to Open3, prints it and returns the output' do
      commands = stub_popen3(stdout: "line1\nline2\n")
      result = nil
      expect { result = runCommand('cd /project && ./gradlew :app:signingReport') }
        .to output("@@[command] cd /project && ./gradlew :app:signingReport\nline1\nline2\n").to_stdout
      expect(commands).to eq(['cd /project && ./gradlew :app:signingReport'])
      expect(result).to eq("line1\nline2\n")
    end

    it 'passes an empty command through unchanged' do
      commands = stub_popen3
      result = nil
      expect { result = runCommand('') }.to output("@@[command] \n").to_stdout
      expect(commands).to eq([''])
      expect(result).to eq('')
    end

    it 'exits with the command status when the command fails' do
      stub_popen3(stderr: "boom\n", success: false)
      expect do
        expect { runCommand('./gradlew') }.to raise_error(SystemExit) { |e| expect(e.status).to eq(1) }
      end.to output(/boom/).to_stdout
    end
  end

  describe '#get_build_variants' do
    it 'runs signingReport for the module and yields variants without test variants' do
      commands = stub_popen3(stdout: SIGNING_REPORT)
      variants = nil
      expect { get_build_variants('/repo', 'app') { |v| variants = v } }.to output.to_stdout
      expect(commands).to eq(['cd /repo && chmod +x ./gradlew && ./gradlew :app:signingReport'])
      expect(variants).to eq(%w[debug release])
    end

    it 'yields an empty list when the report has no variants' do
      stub_popen3(stdout: "BUILD SUCCESSFUL\n")
      variants = nil
      expect { get_build_variants('/repo', 'app') { |v| variants = v } }.to output.to_stdout
      expect(variants).to eq([])
    end

    it 'exits when signingReport fails' do
      stub_popen3(stderr: "FAILURE\n", success: false)
      expect do
        expect { get_build_variants('/repo', 'app') { |_v| nil } }.to raise_error(SystemExit)
      end.to output(/FAILURE/).to_stdout
    end
  end

  describe '#trim_to_relative_path' do
    it 'replaces the repository path with a dot' do
      expect(trim_to_relative_path('/repo', '/repo/android')).to eq('./android')
    end

    it 'returns a dot for the repository root itself' do
      expect(trim_to_relative_path('/repo', '/repo')).to eq('.')
    end

    it 'leaves a path outside the repository unchanged' do
      expect(trim_to_relative_path('/repo', '/other/android')).to eq('/other/android')
    end

    it 'raises with context for a nil path' do
      expect { trim_to_relative_path('/repo', nil) }
        .to raise_error(RuntimeError, /trim_to_relative_path: expected an absolute path, got nil/)
    end
  end

  describe '#get_module_with_variants' do
    before do
      write_file('android/settings.gradle', "include ':app'\n")
      write_file('android/app/build.gradle', "apply plugin: 'com.android.application'\n")
    end

    it 'returns every application module with its variants' do
      commands = stub_popen3(stdout: SIGNING_REPORT)
      result = nil
      expect { result = get_module_with_variants(tmpdir, SETTINGS_FILES, BUILD_FILES, 'JavaKotlin') }
        .to output.to_stdout
      expect(result).to eq('modules' => [{ 'modulePath' => './android', 'module' => 'app',
                                            'variants' => %w[debug release] }])
      expect(commands).to eq(["cd #{tmpdir}/android && chmod +x ./gradlew && ./gradlew :app:signingReport"])
    end

    it 'installs JavaScript dependencies first for React Native projects' do
      commands = stub_popen3(stdout: SIGNING_REPORT)
      expect { get_module_with_variants(tmpdir, SETTINGS_FILES, BUILD_FILES, 'ReactNative') }.to output.to_stdout
      expect(commands.first).to eq("cd #{tmpdir} && if [ -f yarn.lock ]; then { yarn install && yarn list --depth=0; } " \
                                   'else npm install; fi')
      expect(commands.size).to eq(2)
    end

    it 'returns no modules when the repository has no Gradle project' do
      empty_repo = File.join(tmpdir, 'empty')
      FileUtils.mkdir_p(empty_repo)
      commands = stub_popen3
      expect(get_module_with_variants(empty_repo, SETTINGS_FILES, BUILD_FILES, 'JavaKotlin')).to eq('modules' => [])
      expect(commands).to eq([])
    end

    it 'raises with context for a nil platform type' do
      expect { get_module_with_variants(tmpdir, SETTINGS_FILES, BUILD_FILES, nil) }
        .to raise_error(RuntimeError, /get_module_with_variants: expected a platform type, got nil/)
    end
  end

  describe 'required environment variables' do
    # All required variables are valid; the variable under test is overridden.
    # The repository has no Gradle project, so no gradle command is run.
    let(:base_env) do
      {
        'AC_PLATFORM_TYPE' => 'JavaKotlin',
        'AC_REPOSITORY_DIR' => tmpdir,
        'AC_ENV_FILE_PATH' => File.join(tmpdir, 'env'),
        'AC_TEMP_DIR' => tmpdir
      }
    end

    def run_main(env)
      Open3.capture3(env, "#{RbConfig.ruby} #{MAIN_RB}")
    end

    it 'writes metadata.json and the output variable when all variables are set' do
      _stdout, stderr, status = run_main(base_env)
      expect(status.success?).to be(true), stderr
      expect(JSON.parse(File.read(File.join(tmpdir, 'metadata.json')))).to eq('modules' => [])
      expect(File.read(File.join(tmpdir, 'env')))
        .to eq("AC_METADATA_OUTPUT_PATH=#{tmpdir}/metadata.json\n")
    end

    {
      'AC_PLATFORM_TYPE' => 'Missing AC_PLATFORM_TYPE variable.',
      'AC_REPOSITORY_DIR' => 'Missing repository path.',
      'AC_ENV_FILE_PATH' => 'Missing environment variable path.',
      'AC_TEMP_DIR' => 'Missing temporary path.'
    }.each do |key, message|
      it "aborts when #{key} is missing" do
        _stdout, stderr, status = run_main(base_env.merge(key => nil))
        expect(status.success?).to be(false)
        expect(stderr).to include(message)
      end

      it "aborts when #{key} is empty" do
        _stdout, stderr, status = run_main(base_env.merge(key => ''))
        expect(status.success?).to be(false)
        expect(stderr).to include(message)
      end
    end
  end
end

# Print the coverage report after all examples have run.
RSpec.configure do |config|
  config.after(:suite) do
    lines = Coverage.result.fetch(MAIN_RB, {})[:lines] || []
    relevant = lines.compact
    covered = relevant.count(&:positive?)
    percent = relevant.empty? ? 0.0 : (covered * 100.0 / relevant.size)
    puts "\nCoverage report"
    puts format('  main.rb: %<covered>d / %<total>d lines (%<percent>.1f%%)',
                covered: covered, total: relevant.size, percent: percent)
    puts '  (top-level script body is exercised via subprocess and is not counted here)'
  end
end
