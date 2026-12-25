/// A saved draft that can never be read again. Any other failure to read one
/// may pass, so nothing may be saved over it.
class DamagedDraft extends FormatException {
  const new() : super("Cannot open saved media draft");
}
