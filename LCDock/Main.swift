import Foundation
import UIKit

@_cdecl("LCDockPluginStart")
public func LCDockPluginStart() {
    DispatchQueue.main.async {
        LCDockOrbitLog("[LCDock] Swift entry running host=\(LCDockOrbitHost())")
        if #available(iOS 16.0, *) {
            LCDPController.shared.start()
        }
    }
}
