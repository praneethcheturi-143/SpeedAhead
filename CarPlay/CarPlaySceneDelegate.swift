// Optional entitlement-gated adapter. Not compiled into the default target.
import UIKit
import CarPlay
import MapKit

@MainActor final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate {
    func templateApplicationScene(_ scene: CPTemplateApplicationScene, didConnect interfaceController: CPInterfaceController, to window: CPWindow) {
        let controller=UIViewController()
        let map=MKMapView(frame:.zero)
        controller.view=map
        map.setRegion(MKCoordinateRegion(center:CLLocationCoordinate2D(latitude:42.8864,longitude:-78.8784),span:MKCoordinateSpan(latitudeDelta:0.06,longitudeDelta:0.06)),animated:false)
        window.rootViewController=controller
        interfaceController.setRootTemplate(CPMapTemplate(),animated:false,completion:nil)
    }
    func templateApplicationScene(_ scene: CPTemplateApplicationScene, didDisconnectInterfaceController interfaceController: CPInterfaceController, from window: CPWindow) { window.rootViewController=nil }
}
