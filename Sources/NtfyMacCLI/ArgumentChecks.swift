import ArgumentParser
import NtfyCore

/// The argument checks several commands share; each is called from a `validate()`.
func validateTopic(_ name: String) throws {
  guard TopicResolver.isValid(name) else {
    throw ValidationError("Invalid topic name \"\(name)\": use 1-64 letters, digits, - or _.")
  }
}

/// `label` is how the message names the value: `Priority` or the option.
func validatePriority(_ value: Int, label: String) throws {
  guard Priority.range.contains(value) else {
    throw ValidationError("\(label) must be 1-5 (got \(value)).")
  }
}

func validateClickURL(_ text: String) throws {
  do {
    _ = try NotifyInput.clickURL(text)
  } catch let failure as CLIFailure {
    throw ValidationError(failure.message)
  }
}
