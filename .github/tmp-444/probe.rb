# frozen_string_literal: true

require "ffi"
require "tmpdir"

module Probe
  extend FFI::Library
  ffi_lib ENV.fetch("PROBE_LIB")
  callback :cb, [:int], :void
  attach_function :call_async, [:cb], :int
end

KEEP = []

def now
  Process.clock_gettime(Process::CLOCK_MONOTONIC)
end

def callback_runs?(seconds = 3)
  queue = Queue.new
  fn = FFI::Function.new(:void, [:int]) { |v| queue << v }
  KEEP << fn
  Probe.call_async(fn)
  deadline = now + seconds
  while queue.empty?
    return false if now > deadline

    sleep 0.01
  end
  queue.pop == 42
end

def dispatchers
  Thread.list.count { |t| t.name == "FFI Callback Dispatcher" && t.alive? }
end

def report(path)
  before = dispatchers
  runs = callback_runs?
  line = "dispatcher threads=#{before} callback runs=#{runs}"
  unless runs
    FFI._async_cb_dispatcher_atfork_child
    line += " | after restarting the dispatcher: #{callback_runs?}"
  end
  File.write("#{path}.tmp", line)
  File.rename("#{path}.tmp", path)
end

def in_child(path)
  report(path)
  Process.exit!(0)
end

APIS = {
  "fork { }" => ->(path) { Process.wait(fork { in_child(path) }) },
  "Kernel.fork { }" => ->(path) { Process.wait(Kernel.fork { in_child(path) }) },
  "Process.fork { }" => ->(path) { Process.wait(Process.fork { in_child(path) }) },
  "Process.fork without a block" => lambda { |path|
    pid = Process.fork
    in_child(path) if pid.nil?
    Process.wait(pid)
  },
  "IO.popen('-')" => ->(path) { IO.popen("-") { |io| io.nil? ? in_child(path) : io.read } },
  "Process.daemon" => lambda { |path|
    # Inside a fork { } child, so the probe itself stays attached.
    Process.wait(fork do
      Process.daemon(true, true)
      in_child(path)
    end)
    300.times { File.exist?(path) ? break : sleep(0.05) }
  }
}.freeze

puts "ruby #{RUBY_VERSION}, ffi #{FFI::VERSION}, Process._fork: #{Process.respond_to?(:_fork)}"
puts format("%-30s dispatcher threads=%d callback runs=%s", "parent", dispatchers, callback_runs?)
Dir.mktmpdir do |dir|
  APIS.each_with_index do |(name, run), i|
    path = File.join(dir, "r#{i}")
    run.call(path)
    puts format("%-30s %s", name, File.exist?(path) ? File.read(path) : "no report")
  end
end
