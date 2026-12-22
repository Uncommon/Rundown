import Rundown

func invalid(_ body: @escaping SyncMainCall.Callback) -> SyncCall.Callback {
  body // expected-error: loses global actor.*MainActor
}
