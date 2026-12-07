# Appcircle Android Metadata

Detect application modules and build variants on your Android Studio project.

Required Input Variables
- `$AC_REPOSITORY_DIR`: Specifies the cloned repository path

Output Variables
- `$AC_METADATA_OUTPUT_PATH`: Metadata output file path.

## Running tests

Unit tests use RSpec and the Ruby standard library only (no Gemfile or Bundler).

```bash
gem install rspec
ruby test/test_main.rb
```

The run prints one line per test and a line coverage report for `main.rb` at the end. Tests never run Gradle, Yarn or npm, never use the network, and only write inside a temporary directory.
