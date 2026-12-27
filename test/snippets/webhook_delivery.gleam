import dream_agent_http/delivery.{
  type Dispatch, type Endpoint, type Failure, type Progress, type Store,
  run_delivery,
}

pub fn process(
  endpoint: Endpoint,
  store: Store,
  dispatch: Dispatch,
) -> Result(Progress, Failure) {
  run_delivery(endpoint, store:, dispatch:)
}
