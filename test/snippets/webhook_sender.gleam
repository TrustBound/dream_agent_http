import dream_agent_http/delivery.{
  type Attempt, type Dispatch, type Failure, type Outcome, type Schedule,
}
import dream_agent_http/sender.{type Destination, Sender, create_dispatch}
import dream_http_client/client.{send}

pub fn bind(
  resolve: fn(Attempt) -> Result(Destination, Failure),
  retry: fn(Attempt, Outcome) -> Schedule,
) -> Dispatch {
  create_dispatch(Sender(resolve, send, retry))
}
