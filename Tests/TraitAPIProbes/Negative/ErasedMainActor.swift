import TraitProbeCore

func invalid(_ body: @escaping SyncMainBody) -> SyncBody {
  body // expected-error: loses global actor.*MainActor
}
