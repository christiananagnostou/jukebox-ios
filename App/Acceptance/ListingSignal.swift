#if DEBUG
  import Foundation
  import notify

  extension FixtureCatalog.ListingGate {
    func listenForRelease(in run: UUID) {
      let name = "dev.jukebox.ios.fixture.listing." + run.uuidString
      var token: Int32 = NOTIFY_TOKEN_INVALID
      let status = notify_register_dispatch(name, &token, .main) { token in
        _ = notify_cancel(token)
        self.release()
        _ = notify_post(name + ".released")
      }
      precondition(status == NOTIFY_STATUS_OK, "Could not register the held listing fixture")
    }
  }
#endif
