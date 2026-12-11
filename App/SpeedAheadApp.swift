import SwiftUI
import Combine
import CoreLocation
import MapKit
import AVFoundation
import GoogleMaps
import GoogleNavigation
import GooglePlaces

@MainActor final class DriveModel: NSObject, ObservableObject, CLLocationManagerDelegate {
    static let shared = DriveModel()
    @Published var active=false
    @Published var fix:Fix?
    @Published var matched:Match?
    @Published var status="Start a research session while parked."
    @Published var replay=false
    @Published var routeStarted=false
    @Published var mile=0.0
    @Published var demoSpeed=38.0
    @Published var voice=false
    @Published var allowOSMBackup=false
    private let manager=CLLocationManager()
    private let speaker=AVSpeechSynthesizer()
    private var roads:[Road]=[]
    private var roadStatus="Waiting for nearby road data…"
    private var freshFix:Fix? {
        guard active, let f=fix, f.accuracy.isFinite, f.accuracy>=0, f.accuracy<=35, abs(Date().timeIntervalSince(f.timestamp))<=15 else{return nil}
        return f
    }
    private var center:Point?, lastRequest:Date?, task:Task<Void,Never>?
    private var loadedAt:Date?, lastBackup:Date?
    private var provider="", failureCount=0
    private let cacheLifetime:TimeInterval=600
    private var coverageRadius:Double { provider == "OpenStreetMap" ? 1200 : 2200 }
    private var refreshRadius:Double { provider == "OpenStreetMap" ? 800 : 1500 }
    private var cacheUsable:Bool {
        guard let center, let loadedAt, let f=freshFix else { return false }
        return Date().timeIntervalSince(loadedAt)<=cacheLifetime && center.distance(to:f.point)<=coverageRadius
    }
    private func refreshIfNeeded(){
        guard active,task==nil,let f=freshFix else{return}
        let delay:TimeInterval = failureCount > 0 ? min(120,30*pow(2,Double(min(failureCount-1,2)))) : 60
        if let lastRequest,Date().timeIntervalSince(lastRequest)<delay{return}
        if failureCount>0 || center==nil || !cacheUsable || center.map({$0.distance(to:f.point)>=refreshRadius}) == true || provider=="OpenStreetMap" {load(f.point)}
    }
    func tick(){updateMatch();refreshIfNeeded()}
    func setBackup(_ enabled:Bool){
        guard !active else{return};allowOSMBackup=enabled
    }
    private var generation=0
    private var announcedZone:Double?
    override init(){super.init();manager.delegate=self;manager.desiredAccuracy=kCLLocationAccuracyBest;manager.distanceFilter=kCLDistanceFilterNone;manager.pausesLocationUpdatesAutomatically=false}
    func start() {
        stop()
        replay = false
        active = true
        status = "Starting GPS…"
        checkAuthorization(requestIfNeeded: true)
    }
    private func checkAuthorization(requestIfNeeded: Bool = false) {
        guard active else { return }
        switch manager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse:
            if fix == nil { status = "GPS active · Waiting for an accurate location…" }
            manager.startUpdatingLocation()
        case .notDetermined:
            status = "Allow location access to start GPS."
            if requestIfNeeded { manager.requestWhenInUseAuthorization() }
        case .denied, .restricted:
            stop()
            status = "Location access unavailable. Check Settings → Privacy & Security → Location Services → SpeedAhead."
        @unknown default:
            stop()
            status = "Unknown location permission status."
        }
    }
    func foregroundResumed() {
        guard active else { return }
        checkAuthorization()
        tick()
    }
    func stop(){generation+=1;active=false;manager.stopUpdatingLocation();task?.cancel();task=nil;fix=nil;matched=nil;roads=[];center=nil;lastRequest=nil;loadedAt=nil;lastBackup=nil;provider="";failureCount=0;roadStatus="Waiting for nearby road data…";status="Session stopped.";speaker.stopSpeaking(at:.immediate)}
    func locationManagerDidChangeAuthorization(_ manager:CLLocationManager) { checkAuthorization() }
    func locationManager(_ manager:CLLocationManager,didFailWithError error:Error) {
        guard active else { return }
        fix=nil; matched=nil
        if let e=error as? CLError, e.code == .denied {
            stop(); status="Location access unavailable. Check iPhone Settings."
        } else {
            status="GPS temporarily unavailable: \(error.localizedDescription)"
        }
    }
    func locationManager(_ manager:CLLocationManager,didUpdateLocations locations:[CLLocation]){guard active,let l=locations.last else{return};let f=Fix(point:Point(lat:l.coordinate.latitude,lon:l.coordinate.longitude),accuracy:l.horizontalAccuracy,heading:l.course>=0 && l.speed>=2 ? l.course:nil,speedMPH:l.speed>=0 ? l.speed*2.236936:nil,timestamp:l.timestamp);fix=f;tick()}
    func updateMatch(){
        guard active else{return}
        guard let f=fix else{matched=nil;return}
        guard abs(Date().timeIntervalSince(f.timestamp))<=15 else{fix=nil;matched=nil;status="GPS reading expired. Waiting for a fresh fix.";return}
        guard let current=freshFix else{matched=nil;status="GPS accuracy insufficient. Waiting for a more accurate fix.";return}
        status=roadStatus
        guard cacheUsable else{matched=nil;if loadedAt != nil && failureCount>0 {status="Road cache expired or outside coverage · Retrying when GPS is available."};return}
        matched=Engine.match(current,roads:roads)
        if matched != nil && matched?.limit == nil {status=roadStatus+" · Speed limit unavailable"}
    }
    private struct OSMEnvelope:Decodable { let elements:[OSMWay];let remark:String? }
    private struct OSMWay:Decodable { let type:String;let id:Int64;let geometry:[Point?]?;let tags:[String:String]? }
    private func fetchPrimary(_ p:Point) async throws -> RoadResponse {
        let lat=String(format:"%.3f",locale:Locale(identifier:"en_US_POSIX"),p.lat),lon=String(format:"%.3f",locale:Locale(identifier:"en_US_POSIX"),p.lon)
        let url=URL(string:"https://speedahead-navigation.vercel.app/api/roads?lat=\(lat)&lon=\(lon)")!
        var req=URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:25)
        req.setValue("application/json",forHTTPHeaderField:"Accept")
        let(data,response)=try await URLSession.shared.data(for:req)
        guard (response as? HTTPURLResponse)?.statusCode==200 else{throw URLError(.badServerResponse)}
        let result=try JSONDecoder().decode(RoadResponse.self,from:data)
        guard !result.elements.isEmpty else {throw URLError(.cannotParseResponse)}
        return result
    }
    private func fetchBackup(_ p:Point) async throws -> [Road] {
        let lat=String(format:"%.3f",locale:Locale(identifier:"en_US_POSIX"),p.lat),lon=String(format:"%.3f",locale:Locale(identifier:"en_US_POSIX"),p.lon)
        let query="[out:json][timeout:15];way(around:1800,\(lat),\(lon))[highway~\"^(motorway|trunk|primary|secondary|tertiary|unclassified|residential|living_street|service|motorway_link|trunk_link|primary_link|secondary_link|tertiary_link)$\"];out geom;"
        var req=URLRequest(url:URL(string:"https://overpass-api.de/api/interpreter")!,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:25)
        req.httpMethod="POST";req.httpBody=Data(query.utf8);req.setValue("text/plain; charset=utf-8",forHTTPHeaderField:"Content-Type");req.setValue("SpeedAhead/1.3 (low-volume research)",forHTTPHeaderField:"User-Agent")
        let(data,response)=try await URLSession.shared.data(for:req)
        guard (response as? HTTPURLResponse)?.statusCode==200 else{throw URLError(.badServerResponse)}
        let result=try JSONDecoder().decode(OSMEnvelope.self,from:data)
        guard result.remark==nil else{throw URLError(.cannotParseResponse)}
        let converted=result.elements.compactMap { w -> Road? in
            guard w.type=="way",let geometry=w.geometry,geometry.count>=2,let raw=w.tags else{return nil}
            guard geometry.allSatisfy({p in p.map{$0.lat.isFinite && $0.lon.isFinite && abs($0.lat)<=90 && abs($0.lon)<=180} ?? false}) else{return nil}
            var tags=["name":raw["name"] ?? raw["ref"] ?? "Unnamed OSM road \(w.id)"]
            if let one=raw["oneway"], ["yes","-1","no"].contains(one){tags["oneway"]=one}
            else if raw["junction"]=="roundabout" || raw["highway"]=="motorway" {tags["oneway"]="yes"}
            // Never infer default limits, convert bare numbers, or use conditional/directional limits.
            let complex=raw.keys.contains{$0.hasPrefix("maxspeed:") && $0 != "maxspeed:type" && $0 != "maxspeed:source"}
            if !complex,raw["oneway"] != "reversible",raw["oneway"] != "alternating",let speed=raw["maxspeed"],speed.hasSuffix(" mph"),let n=Int(speed.dropLast(4)),(5...85).contains(n){tags["maxspeed"]="\(n) mph"}
            return Road(id:"osm-\(w.id)",geometry:geometry,tags:tags)
        }
        guard !converted.isEmpty else{throw URLError(.cannotParseResponse)}
        return converted
    }
    private func installRoads(_ items:[Road],from source:String,at point:Point){
        roads=items;center=point;loadedAt=Date();provider=source
        roadStatus="\(source) · \(items.count) road records · Unverified estimates"
        updateMatch()
    }
    func load(_ p:Point){
        lastRequest=Date();let g=generation
        roadStatus="Refreshing nearby NYSDOT road data…";updateMatch()
        let rounded=Point(lat:(p.lat*1000).rounded()/1000,lon:(p.lon*1000).rounded()/1000)
        task=Task{[weak self] in
            guard let self else{return}
            defer{if self.generation==g{self.task=nil}}
            do {
                let result=try await self.fetchPrimary(rounded)
                guard self.active,self.generation==g,!Task.isCancelled else{return}
                self.failureCount=0;self.installRoads(result.elements,from:result.provider,at:rounded)
            } catch {
                guard self.active,self.generation==g,!Task.isCancelled else{return}
                self.failureCount=min(self.failureCount+1,8)
                if self.cacheUsable {
                    self.roadStatus="NYSDOT refresh failed · Cached \(self.provider) estimates · Retrying automatically"
                    self.updateMatch();return
                }
                self.matched=nil
                if self.allowOSMBackup && (self.lastBackup.map{Date().timeIntervalSince($0)>=300} ?? true) {
                    self.lastBackup=Date();self.roadStatus="NYSDOT unavailable · Trying optional OpenStreetMap backup…";self.updateMatch()
                    do {
                        let items=try await self.fetchBackup(rounded)
                        guard self.active,self.generation==g,!Task.isCancelled else{return}
                        self.installRoads(items,from:"OpenStreetMap",at:rounded);return
                    } catch { guard self.active,self.generation==g,!Task.isCancelled else{return} }
                }
                self.roadStatus="Road data unavailable · Retrying automatically. Follow posted signs."
                self.updateMatch()
            }
        }
    }
    func setReplay(_ enabled:Bool){stop();replay=enabled;routeStarted=false;mile=0;announcedZone=nil;status=enabled ? "Synthetic replay, not live road data.":"Start a live research session."}
    var speed:Double? { replay ? demoSpeed : freshFix?.speedMPH }
    var limit:Int? { replay ? Replay.current(at:mile) : cacheUsable ? matched?.limit : nil }
    var currentRoad:String? { cacheUsable ? matched?.name : nil }
    var currentFix:Fix? { freshFix }
    var upcoming:[Zone] { replay ? Replay.upcoming(at:mile,routeStarted:routeStarted):[] }
    func replayChanged(){guard replay,routeStarted,voice,let next=upcoming.first(where:{$0.limit<Replay.current(at:mile)}),next.mile<=0.3 else{return};let key=((mile+next.mile)*1000).rounded();guard announcedZone != key else{return};announcedZone=key;let u=AVSpeechUtterance(string:"Demo. Lower speed limit ahead, \(next.limit) miles per hour.");speaker.speak(u)}
}
@main struct SpeedAheadApp: App {
    @StateObject private var model = DriveModel.shared

    init() {
        let apiKey = "YOUR_GOOGLE_MAPS_API_KEY"

        GMSServices.provideAPIKey(apiKey)
        GMSPlacesClient.provideAPIKey(apiKey)
    }

    var body: some Scene {
        WindowGroup {
            TabView {
                PredictiveNavigationView()
                    .tabItem {
                        Label(
                            "Navigate",
                            systemImage: "location.north.line"
                        )
                    }
                FreeDriveView()
                    .tabItem {
                        Label("Free Drive", systemImage: "location.fill")
                    }
                Dashboard(model: model)
                    .tabItem {
                        Label("SpeedAhead", systemImage: "speedometer")
                    }

                GoogleMapPreview()
                    .tabItem {
                        Label("Google Maps", systemImage: "map")
                    }
            }
        }
    }
}
struct Dashboard:View {
    @ObservedObject var model:DriveModel
    @Environment(\.scenePhase) private var phase
    let timer=Timer.publish(every:2,on:.main,in:.common).autoconnect()
    var body:some View {
        ScrollView { VStack(alignment:.leading,spacing:18){
            Text("SpeedAhead").font(.largeTitle.bold());Text("Native beta 1.3 · Road-data resilience · Not for driving").font(.subheadline).foregroundStyle(.secondary)
            Text("Operate only parked or as a passenger. Posted signs override mapped estimates.").font(.footnote).padding(12).frame(maxWidth:.infinity,alignment:.leading).background(.orange.opacity(0.17),in:RoundedRectangle(cornerRadius:12))
            HStack(spacing:12){tile("LIVE SPEED",model.speed.map{String(format:"%.1f",$0)} ?? "—",model.replay ? "MPH · DEMO":"MPH · GPS",white:false,above:model.speed.map{$0>Double(model.limit ?? Int.max)} ?? false);tile("ROAD LIMIT",model.limit.map(String.init) ?? "—",model.replay ? "MPH · DEMO":"MPH · MAPPED",white:true,above:false)}
            Text(model.replay ? "Synthetic example road":model.currentRoad ?? "No confident live road match").font(.headline)
            if let speed=model.speed,let limit=model.limit {let delta=speed-Double(limit);Text(String(format:"%.1f MPH %@ mapped limit",abs(delta),delta>0 ? "above":delta<0 ? "below":"at")).foregroundStyle(delta>0 ? Color.orange:Color.secondary)}
            Text(model.status).font(.footnote).foregroundStyle(.secondary)
            HStack { Button(model.active ? "GPS session active" : "Start live session"){model.start()}.buttonStyle(.borderedProminent).disabled(model.active);Button("Stop"){model.stop()}.buttonStyle(.bordered).disabled(!model.active) }
            if let f=model.currentFix { Map(initialPosition:.region(MKCoordinateRegion(center:CLLocationCoordinate2D(latitude:f.point.lat,longitude:f.point.lon),span:MKCoordinateSpan(latitudeDelta:0.02,longitudeDelta:0.02)))) { Marker("GPS fix",coordinate:CLLocationCoordinate2D(latitude:f.point.lat,longitude:f.point.lon)) }.frame(height:190).clipShape(RoundedRectangle(cornerRadius:14));Text("Estimated GPS accuracy ±\(Int(max(0,f.accuracy))) m").font(.caption) }
            Divider()
            Toggle("Optional OpenStreetMap backup",isOn:Binding(get:{model.allowOSMBackup},set:{model.setBackup($0)})).disabled(model.active)
            Text("Off by default. If enabled before starting a session, rounded area coordinates may also be sent to public Overpass servers after NYSDOT fails. Research use only; coverage and limits are unverified. Cached road data is held in memory for up to 10 minutes and cleared when stopped.").font(.caption).foregroundStyle(.secondary)
            Link("© OpenStreetMap contributors · ODbL",destination:URL(string:"https://www.openstreetmap.org/copyright")!).font(.caption)
            Divider();Toggle("Synthetic route replay",isOn:Binding(get:{model.replay},set:{model.setReplay($0)}))
            if model.replay { Text("Demonstration only — fictional zones").font(.caption.bold()).foregroundStyle(.orange);Button(model.routeStarted ? "End demo route":"Start demo route"){model.routeStarted.toggle();model.announcedReset()}.buttonStyle(.borderedProminent);Text("Replay position: \(model.mile, specifier:"%.2f") mi");Slider(value:$model.mile,in:0...3,step:0.01).onChange(of:model.mile){_,_ in model.replayChanged()};Text("Demo speed: \(model.demoSpeed,specifier:"%.0f") MPH");Slider(value:$model.demoSpeed,in:0...75);Toggle("Demo voice alerts",isOn:$model.voice)
                if model.routeStarted {Text("Upcoming speed zones").font(.headline);ForEach(model.upcoming){z in HStack{Text("In \(z.mile,specifier:"%.2f") mi");Spacer();Text("\(z.limit) MPH").bold()}};if model.upcoming.isEmpty{Text("End of demo route").foregroundStyle(.secondary)}}
            }
            Text("Live mode uses the existing western NY backend. Starting a session sends rounded area coordinates to Vercel and NYSDOT; providers may log requests. No background tracking. Live destination routing and sign recognition are not included in this native build.").font(.caption).foregroundStyle(.secondary)
        }.padding(20)}.onReceive(timer){_ in if model.active {model.tick()}}.onChange(of:phase){_,p in
            if p == .background && model.active {model.stop()}
            else if p == .active {model.foregroundResumed()}
        }
    }
    func tile(_ title:String,_ value:String,_ unit:String,white:Bool,above:Bool)->some View {VStack(spacing:8){Text(title).font(.caption.bold()).minimumScaleFactor(0.65).lineLimit(1);Text(value).font(.system(size:48,weight:.bold,design:.rounded)).monospacedDigit().minimumScaleFactor(0.45).lineLimit(1);Text(unit).font(.caption2.bold())}.padding(12).frame(maxWidth:.infinity,minHeight:138).foregroundStyle(white ? Color.black:above ? Color.orange:Color.white).background(white ? Color.white:Color(red:0.07,green:0.13,blue:0.2),in:RoundedRectangle(cornerRadius:15)).overlay(RoundedRectangle(cornerRadius:15).stroke(above ? Color.orange:Color.gray.opacity(0.55),lineWidth:2))}
}
extension DriveModel { func announcedReset(){announcedZone=nil;if !routeStarted {speaker.stopSpeaking(at:.immediate)} else {replayChanged()}} }
struct GoogleMapPreview: UIViewControllerRepresentable {

    func makeUIViewController(context: Context) -> GoogleNavController {
        GoogleNavController()
    }

    func updateUIViewController(
        _ uiViewController: GoogleNavController,
        context: Context
    ) {}
}

class GoogleNavController: UIViewController {

    private var mapView: GMSMapView!
    private let navButton = UIButton(type: .system)
    private let searchField = UITextField()
    private let searchButton = UIButton(type: .system)
    private let startButton = UIButton(type: .system)
    private let stopButton = UIButton(type: .system)
    private let statusLabel = UILabel()

    override func viewDidLoad() {
        super.viewDidLoad()

        view.backgroundColor = .systemBackground

        let options = GMSMapViewOptions()

        options.camera = GMSCameraPosition.camera(
            withLatitude: 42.8864,
            longitude: -78.8784,
            zoom: 14
        )

        mapView = GMSMapView(options: options)
        mapView.isTrafficEnabled = true
        mapView.settings.compassButton = true

        navButton.setTitle("Enable Google Navigation", for: .normal)
        navButton.addTarget(
            self,
            action: #selector(enableNavigation),
            for: .touchUpInside
        )

        searchField.placeholder = "Enter destination"
        searchField.borderStyle = .roundedRect
        searchField.clearButtonMode = .whileEditing
        searchField.isEnabled = false

        searchButton.setTitle("Search", for: .normal)
        searchButton.isEnabled = false
        searchButton.addTarget(
            self,
            action: #selector(searchDestination),
            for: .touchUpInside
        )

        startButton.setTitle("Start Navigation", for: .normal)
        startButton.isEnabled = false
        startButton.addTarget(
            self,
            action: #selector(startNavigation),
            for: .touchUpInside
        )

        stopButton.setTitle("Stop", for: .normal)
        stopButton.isEnabled = false
        stopButton.addTarget(
            self,
            action: #selector(stopNavigation),
            for: .touchUpInside
        )

        statusLabel.text = "Research preview — use while parked or as a passenger."
        statusLabel.font = .systemFont(ofSize: 12)
        statusLabel.numberOfLines = 0

        let searchRow = UIStackView(
            arrangedSubviews: [searchField, searchButton]
        )
        searchRow.spacing = 10

        let buttonRow = UIStackView(
            arrangedSubviews: [startButton, stopButton]
        )
        buttonRow.distribution = .fillEqually

        let controls = UIStackView(
            arrangedSubviews: [
                navButton,
                searchRow,
                buttonRow,
                statusLabel
            ]
        )

        controls.axis = .vertical
        controls.spacing = 8

        controls.translatesAutoresizingMaskIntoConstraints = false
        mapView.translatesAutoresizingMaskIntoConstraints = false

        view.addSubview(controls)
        view.addSubview(mapView)

        NSLayoutConstraint.activate([
            controls.topAnchor.constraint(
                equalTo: view.safeAreaLayoutGuide.topAnchor,
                constant: 8
            ),
            controls.leadingAnchor.constraint(
                equalTo: view.leadingAnchor,
                constant: 12
            ),
            controls.trailingAnchor.constraint(
                equalTo: view.trailingAnchor,
                constant: -12
            ),
            mapView.topAnchor.constraint(
                equalTo: controls.bottomAnchor,
                constant: 8
            ),
            mapView.leadingAnchor.constraint(
                equalTo: view.leadingAnchor
            ),
            mapView.trailingAnchor.constraint(
                equalTo: view.trailingAnchor
            ),
            mapView.bottomAnchor.constraint(
                equalTo: view.safeAreaLayoutGuide.bottomAnchor
            )
        ])
    }

    @objc private func enableNavigation() {

        let options = GMSNavigationTermsAndConditionsOptions(
            companyName: "SpeedAhead"
        )

        GMSNavigationServices.showTermsAndConditionsDialogIfNeeded(
            with: options
        ) { accepted in

            guard accepted else { return }

            self.mapView.isNavigationEnabled = true
            self.mapView.isMyLocationEnabled = true
            self.mapView.shouldDisplaySpeedLimit = true
            self.mapView.shouldDisplaySpeedometer = true

            if self.mapView.isNavigationEnabled {
                self.navButton.setTitle(
                    "Navigation Enabled",
                    for: .normal
                )

                self.navButton.backgroundColor = .systemGreen
                self.navButton.setTitleColor(.white, for: .disabled)
                self.navButton.isEnabled = false

                self.searchField.isEnabled = true
                self.searchButton.isEnabled = true
                self.statusLabel.text = "Enter your destination while parked."
            }
        }
    }

    @objc private func searchDestination() {

        let query = searchField.text?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        guard !query.isEmpty else { return }

        searchField.resignFirstResponder()
        searchButton.isEnabled = false
        statusLabel.text = "Searching Google Places..."

        let request = GMSAutocompleteRequest(query: query)

        GMSPlacesClient.shared().fetchAutocompleteSuggestions(
            from: request
        ) { results, error in

            self.searchButton.isEnabled = true

            if let error = error {
                self.statusLabel.text = error.localizedDescription
                return
            }

            let places = (results ?? []).compactMap {
                $0.placeSuggestion
            }

            guard !places.isEmpty else {
                self.statusLabel.text = "No destinations found."
                return
            }

            self.statusLabel.text = "Select a destination."

            let alert = UIAlertController(
                title: "Select Destination",
                message: "Search results from Google",
                preferredStyle: .alert
            )

            for place in places {

                let name = place.attributedFullText.string

                alert.addAction(UIAlertAction(
                    title: name,
                    style: .default
                ) { _ in

                    self.calculateRoute(
                        placeID: place.placeID,
                        name: name
                    )
                })
            }

            alert.addAction(UIAlertAction(
                title: "Cancel",
                style: .cancel
            ))

            self.present(alert, animated: true)
        }
    }

    private func calculateRoute(
        placeID: String,
        name: String
    ) {

        guard let navigator = mapView.navigator,
              let waypoint = GMSNavigationWaypoint(
                placeID: placeID,
                title: name
              ) else {
            statusLabel.text = "Navigation unavailable."
            return
        }

        navigator.clearDestinations()

        searchField.text = name
        searchButton.isEnabled = false
        startButton.isEnabled = false
        stopButton.isEnabled = false

        statusLabel.text = "Calculating route..."

        navigator.setDestinations(
            [waypoint],
            callback: { routeStatus in

                self.searchButton.isEnabled = true

                guard routeStatus == .OK else {
                    self.statusLabel.text =
                        "Route unavailable: \(routeStatus)"
                    return
                }

                self.startButton.isEnabled = true
                self.stopButton.isEnabled = true
                self.statusLabel.text = "Route ready."
            }
        )
    }

    @objc private func startNavigation() {

        guard let navigator = mapView.navigator else {
            return
        }

        navigator.isGuidanceActive = true
        mapView.cameraMode = .following

        mapView.shouldDisplaySpeedLimit = true
        mapView.shouldDisplaySpeedometer = true

        startButton.isEnabled = false
        stopButton.isEnabled = true
        searchButton.isEnabled = false
        searchField.isEnabled = false

        statusLabel.text = "Navigation active. Follow posted signs."
    }

    @objc private func stopNavigation() {

        mapView.navigator?.isGuidanceActive = false
        mapView.navigator?.clearDestinations()

        startButton.isEnabled = false
        stopButton.isEnabled = false
        searchField.isEnabled = true
        searchButton.isEnabled = true

        statusLabel.text = "Navigation stopped."
    }
}
