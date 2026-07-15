# frozen_string_literal: true

require "thread"
require_relative "worker"

module Lumin
  class ParallelExecutor
    Assignment = Data.define(:worker, :paths)

    def initialize(config:, registry:, count:, worker_class: Worker)
      @config = config
      @registry = registry
      @count = count
      @worker_class = worker_class
    end

    def call(files, **options)
      if Process.respond_to?(:fork)
        process_parallel(files, options)
      else
        thread_parallel(files, options)
      end
    end

    private

    def process_parallel(files, options)
      workers = []
      queue = build_jobs(files)
      active = {}
      @count.times do
        worker = spawn_worker(options)
        workers << worker
        assign(worker, queue.shift, active)
      end

      collect_process_results(active, queue, workers, options)
    ensure
      workers&.each { |worker| shutdown_worker(worker) }
    end

    def collect_process_results(active, queue, workers, options)
      results = []
      until active.empty?
        ready, = IO.select(active.keys)
        ready.each do |reader|
          assignment = active.fetch(reader)
          batch = receive_result(reader, assignment)
          results.concat(batch)
          if worker_failure?(batch)
            retire_worker(assignment.worker, reader, active)
            start_replacement(queue, active, workers, options) unless queue.empty?
          elsif queue.empty?
            stop_worker(assignment.worker, reader, active)
          else
            assign(assignment.worker, queue.shift, active)
          end
        end
      end
      results
    end

    def spawn_worker(options)
      job_reader, job_writer = IO.pipe
      result_reader, result_writer = IO.pipe
      worker = @worker_class.new(config: @config, registry: @registry)
      pid = fork do
        job_writer.close
        result_reader.close
        run_child(worker, job_reader, result_writer, options)
      end
      job_reader.close
      result_writer.close
      { pid: pid, job_writer: job_writer, result_reader: result_reader }
    end

    def run_child(worker, job_reader, result_writer, options)
      loop do
        paths = Marshal.load(job_reader)
        break if paths.nil?

        Marshal.dump(paths.map { |path| worker.call(path, **options) }, result_writer)
        result_writer.flush
      end
      exit! 0
    rescue EOFError
      exit! 0
    rescue StandardError
      exit! 1
    end

    def send_job(worker, path)
      Marshal.dump(path, worker.fetch(:job_writer))
      worker.fetch(:job_writer).flush
    end

    def assign(worker, paths, active)
      send_job(worker, paths)
      active[worker.fetch(:result_reader)] = Assignment.new(worker: worker, paths: paths)
    end

    def receive_result(reader, assignment)
      Marshal.load(reader)
    rescue EOFError, TypeError => error
      assignment.paths.map do |path|
        Worker::FileResult.new(
          path: path,
          offenses: [],
          corrected: false,
          diff: nil,
          warnings: [],
          error: "worker process ended before returning a result (#{error.class})",
          content_digest: nil,
          fingerprint: nil
        )
      end
    end

    def start_replacement(queue, active, workers, options)
      worker = spawn_worker(options)
      workers << worker
      assign(worker, queue.shift, active)
    end

    def worker_failure?(batch)
      batch.any? && batch.all? { |result| result.error&.start_with?("worker process") }
    end

    def build_jobs(files)
      batch_size = [[files.length / (@count * 64), 1].max, 8].min
      files.each_slice(batch_size).to_a
    end

    def stop_worker(worker, reader, active)
      send_job(worker, nil)
      worker.fetch(:job_writer).close
      reader.close
      wait_for(worker)
      active.delete(reader)
    end

    def retire_worker(worker, reader, active)
      worker.fetch(:job_writer).close unless worker.fetch(:job_writer).closed?
      reader.close unless reader.closed?
      wait_for(worker)
      active.delete(reader)
    end

    def shutdown_worker(worker)
      return if worker[:waited]

      send_job(worker, nil) unless worker[:job_writer]&.closed?
    rescue Errno::EPIPE, IOError
      nil
    ensure
      worker[:job_writer]&.close unless worker[:job_writer]&.closed?
      worker[:result_reader]&.close unless worker[:result_reader]&.closed?
      wait_for(worker)
    end

    def wait_for(worker)
      return if worker[:waited]

      Process.wait(worker.fetch(:pid))
      worker[:waited] = true
    rescue Errno::ECHILD
      worker[:waited] = true
    end

    def thread_parallel(files, options)
      queue = Queue.new
      build_jobs(files).each { |paths| queue << paths }
      @count.times { queue << nil }
      results = Queue.new
      threads = Array.new(@count) do
        Thread.new do
          worker = @worker_class.new(config: @config, registry: @registry)
          while (paths = queue.pop)
            results << paths.map { |path| worker.call(path, **options) }
          end
        end
      end
      threads.each(&:join)
      batches = Array.new(build_jobs(files).length) { results.pop }
      batches.flatten
    end
  end
end
