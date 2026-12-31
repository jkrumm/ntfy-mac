import NtfyCore

public actor InMemoryConfigStore: ConfigStore {
  private var config: Config
  private var broken = false
  /// How often the config was read, by `load` or `loadChecked`.
  public private(set) var readCount = 0

  /// How often the config was written, by `save` or `update`.
  public private(set) var writeCount = 0

  public init(_ config: Config = Config()) {
    self.config = config
  }

  /// From now on reads behave like `FileConfigStore` over a malformed file: `load` answers with an
  /// empty config and `loadChecked` throws. Writes are not modelled.
  public func breakFile() { broken = true }

  public func load() -> Config {
    readCount += 1
    return broken ? Config() : config
  }

  public func loadChecked() throws(NtfyError) -> Config {
    readCount += 1
    if broken { throw .storage("config.json is not valid JSON") }
    return config
  }

  public func save(_ config: Config) {
    writeCount += 1
    self.config = config
  }

  public func update(_ change: @Sendable (inout Config) -> Void) {
    writeCount += 1
    change(&config)
  }
}
