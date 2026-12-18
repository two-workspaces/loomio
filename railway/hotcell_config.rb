# frozen_string_literal: true

# Upstream's limits for image, PDF and video processing, with fewer files at once: their four
# parallel conversions are sized for a server of their own, this one shares its memory with the app.
small = File.read("/sys/fs/cgroup/memory.max").to_i.then { |bytes| bytes.positive? && bytes < 1_900_000_000 } rescue false
HotCell.limits concurrency: small ? 1 : 2, queue_size: 8, deadline: 60, memory: 1536 * 1024**2
