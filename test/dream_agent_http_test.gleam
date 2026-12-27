//// Exercise the mounted route through Dream's controller chain.

import dream_agent_http/a2a_test
import dream_agent_http/authority_test
import dream_agent_http/decisions_test
import dream_agent_http/delivery_test
import dream_agent_http/discovery_test
import dream_agent_http/events_test
import dream_agent_http/frames_test
import dream_agent_http/live_test
import dream_agent_http/peer_test
import dream_agent_http/reconciliation_test
import dream_agent_http/routes_test.{tests}
import dream_agent_http/runs_test
import dream_agent_http/schedules_test
import dream_agent_http/sender_test
import dream_agent_http/topics_test
import dream_agent_http/webhook_test
import dream_agent_http/webhook_worker_test
import dream_test/coverage.{json_path, minimum_percent, show_missing}
import dream_test/reporters/bdd
import dream_test/runner.{exit_on_failure, results_reporters, run}

pub fn main() {
  runner.new([
    tests(),
    a2a_test.tests(),
    authority_test.tests(),
    decisions_test.tests(),
    delivery_test.tests(),
    discovery_test.tests(),
    events_test.tests(),
    frames_test.tests(),
    live_test.tests(),
    peer_test.tests(),
    reconciliation_test.tests(),
    runs_test.tests(),
    schedules_test.tests(),
    sender_test.tests(),
    topics_test.tests(),
    webhook_test.tests(),
    webhook_worker_test.tests(),
  ])
  |> results_reporters([bdd.new()])
  |> runner.coverage(
    coverage.new()
    |> show_missing()
    |> minimum_percent(100.0)
    |> json_path("build/coverage/coverage.json"),
  )
  |> exit_on_failure()
  |> run()
}
