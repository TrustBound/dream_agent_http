import dream_access.{type Principal}
import dream_agent/event.{type EventId}
import dream_agent_http/delivery.{
  type Endpoint, type Failure, type History, type Receipt, load_receipts,
}

pub fn inspect(
  history: History,
  endpoint: Endpoint,
  event: EventId,
  reader: Principal,
) -> Result(List(Receipt), Failure) {
  load_receipts(history, endpoint:, event:, by: reader)
}
