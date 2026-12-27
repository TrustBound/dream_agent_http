import dream_agent_http/webhook.{
  type KeyError, type SigningKey, create_signing_key,
}

pub fn decode(secret: String) -> Result(SigningKey, KeyError) {
  create_signing_key(secret)
}
