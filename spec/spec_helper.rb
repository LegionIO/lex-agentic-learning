# frozen_string_literal: true

require 'bundler/setup'
require 'legion/logging'
require 'legion/settings'
require 'legion/cache/helper'
require 'legion/crypt/helper'
require 'legion/data/helper'
require 'legion/json/helper'
require 'legion/transport'

module Legion
  module Extensions
    module Helpers
      module Lex
        include Legion::Logging::Helper
        include Legion::Settings::Helper
        include Legion::Cache::Helper
        include Legion::Crypt::Helper
        include Legion::Data::Helper
        include Legion::JSON::Helper
        include Legion::Transport::Helper
      end
    end

    module Actors
      class Every
        include Legion::Extensions::Helpers::Lex
      end

      class Once
        include Legion::Extensions::Helpers::Lex

        class << self
          attr_reader :actor_options

          %i[use_runner generate_task check_subtask remote_invocable].each do |option|
            define_method(option) { |value| (@actor_options ||= {})[option] = value }
          end
        end

        def cancel(**)
          @once_cancelled = true
        end
      end
    end
  end
end
$LOADED_FEATURES << 'legion/extensions/actors/every'
$LOADED_FEATURES << 'legion/extensions/actors/once'

require 'legion/extensions/agentic/learning'

RSpec.shared_context 'isolated learning settings' do
  let(:learning) { Legion::Settings[:extensions][:agentic][:learning] }

  around do |example|
    agentic = Legion::Settings[:extensions][:agentic]
    original = agentic[:learning]
    agentic[:learning] = original.transform_values(&:dup)
    example.run
  ensure
    agentic[:learning] = original
  end
end

RSpec.configure do |config|
  config.example_status_persistence_file_path = '.rspec_status'
  config.disable_monkey_patching!
  config.expect_with(:rspec) { |c| c.syntax = :expect }
end
