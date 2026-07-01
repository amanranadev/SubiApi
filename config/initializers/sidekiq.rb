# Configure Sidekiq
Sidekiq.configure_server do |config|
  config.redis = { url: ENV.fetch("REDIS_URL") { "redis://localhost:6379/1" } }

  # Load sidekiq-cron schedule
  config.on(:startup) do
    schedule_file = Rails.root.join("config", "schedule.yml")

    if File.exist?(schedule_file) && Sidekiq.server?
      schedule = YAML.load_file(schedule_file)

      # Load schedule without triggering immediate execution
      # This prevents jobs from running immediately on deployment/restart
      schedule.each do |name, options|
        job = Sidekiq::Cron::Job.find(name: name.to_s)

        if job
          # Update existing job - preserve status and don't trigger immediately
          # Only update if the cron schedule or other options have changed
          needs_update = false
          updates = {}

          # Safely access cron attribute (may not be direct method in all versions)
          current_cron = job.respond_to?(:cron) ? job.cron : job.instance_variable_get(:@cron)

          if current_cron != options["cron"]
            updates[:cron] = options["cron"]
            needs_update = true
          end

          # Safely check queue attribute if accessible
          # Some versions of sidekiq-cron don't expose queue as a method
          begin
            current_queue = if job.respond_to?(:queue)
                              job.queue
            elsif job.respond_to?(:queue_name)
                              job.queue_name
            elsif job.instance_variable_defined?(:@queue)
                              job.instance_variable_get(:@queue)
            else
                              nil
            end

            expected_queue = options["queue"] || "default"
            if current_queue && current_queue != expected_queue
              updates[:queue] = expected_queue
              needs_update = true
            elsif !current_queue && expected_queue != "default"
              # If we can't read current queue but want a non-default queue, update it
              updates[:queue] = expected_queue
              needs_update = true
            end
          rescue => e
            # If queue access fails, just log and continue (queue update is optional)
            Rails.logger.debug "Could not access queue for job #{name}: #{e.message}"
          end

          if needs_update
            # Update without triggering immediate execution
            job.update(updates)
            Rails.logger.info "Updated cron job #{name} with new configuration"
          end
        else
          # Create new job - it will schedule based on cron, not run immediately
          # Set status to enabled but don't trigger on creation
          Sidekiq::Cron::Job.create(
            name: name.to_s,
            cron: options["cron"],
            class: options["class"],
            queue: options["queue"] || "default",
            active_job: options["active_job"] || false,
            description: options["description"]
          )
          Rails.logger.info "Created new cron job #{name} with schedule: #{options['cron']}"
        end
      end

      # Remove any cron jobs that are no longer in the schedule file
      existing_jobs = Sidekiq::Cron::Job.all.map(&:name)
      schedule_job_names = schedule.keys.map(&:to_s)
      jobs_to_remove = existing_jobs - schedule_job_names

      jobs_to_remove.each do |job_name|
        job = Sidekiq::Cron::Job.find(name: job_name)
        if job
          job.destroy
          Rails.logger.info "Removed cron job #{job_name} (no longer in schedule)"
        end
      end

      Rails.logger.info "Loaded sidekiq-cron schedule from #{schedule_file} (jobs will run according to their cron schedules, not immediately)"
    end
  end
end

Sidekiq.configure_client do |config|
  config.redis = { url: ENV.fetch("REDIS_URL") { "redis://localhost:6379/1" } }
end
