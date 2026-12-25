import NtfyCore

public actor InMemoryConfigStore: ConfigStore {
  private var config: Config
  private var broken = false

  public init(_ config: Config = Config()) {
    self.config = config
  }

  /// From now on reads behave like `FileConfigStore` over a malformed file: `load` answers with an
  /// empty config and `loadChecked` throws. Writes are not modelled.
  public func breakFile() { broken = true }

  public func load() -> Config { broken ? Config() : config }

  public func loadChecked() throws(NtfyError) -> Config {
    if broken { throw .storage("config.json is not valid JSON") }
    return config
  }

  public func save(_ config: Config) { self.config = config }
  public func update(_ change: @Sendable (inout Config) -> Void) { change(&config) }
}
