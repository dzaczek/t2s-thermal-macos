import Cocoa
import AVFoundation

/// The live thermal view, its measurement tools and the capture controls.
final class ThermalViewController: NSViewController, NSMenuItemValidation, NSTextFieldDelegate {

    // Window geometry is independent of the shared renderer's output size.
    static let panelWidth: CGFloat = 300
    static var contentWidth: CGFloat { 1380 }
    static var contentHeight: CGFloat {
        900
    }

    /// Content height for a given plot position; only the docked plots add
    /// height, the inline sparklines are drawn into the image itself.
    static func contentHeight(for position: ChartPosition) -> CGFloat {
        contentHeight + (position == .above || position == .below ? chartHeight : 0)
    }

    private let capture = ThermalCapture()
    private var cameraControl: UVCControl?
    private var requestingCameraPermission = false
    private let calibration = Calibration()
    private let virtualCam = VirtualCameraFeed()
    private let rgbCamera = VisibleCamera()
    private var rgbPanel: RGBAlignmentPanel?
    private let measurements = MeasurementStore()
    let recorder = Recorder()
    private let history = TemperatureHistory()

    /// Where the live trend plot goes, if anywhere.
    enum ChartPosition: Int { case off, above, below, inline }
    var chartPosition: ChartPosition = .off { didSet { syncWorkspace(); layoutImageAndChart() } }
    private static let chartHeight: CGFloat = 170

    var palette: Palette = .ironbow { didSet { syncWorkspace() } }
    private var referenceTemp = Calibration.defaultRoomTemp
    var publishToVirtualCam = true { didSet { syncWorkspace() } }

    var manualRange = false { didSet { syncWorkspace() } }
    private var manualMin = 15.0
    private var manualMax = 40.0
    private var isothermAbove: Double?
    private var isothermBelow: Double?

    /// The built-in readouts. Hiding one removes both its marker and its
    /// trace, so what is on screen is what is plotted and logged.
    var showMax = true { didSet { syncWorkspace() } }
    var showMin = true { didSet { syncWorkspace() } }
    var showCentre = true { didSet { syncWorkspace() } }

    private let changeDetector = ChangeDetector()
    var detectChanges = false { didSet { syncWorkspace() } }

    /// Display only; see DisplayEnhancer.
    private let enhancer = DisplayEnhancer()
    private let upscaler = SuperResolution()
    var upscaling: SuperResolution.Network { upscaler.network }
    var reducesNoise: Bool {
        measurementRange == .high ? enhancer.reducesHighRangeNoise : enhancer.reducesNoise
    }
    var enhancesDetail: Bool { enhancer.enhancesDetail }
    var autoContrast: Bool { enhancer.autoContrast }

    /// Protected by frameLock, with the values it was last given.
    private var comparison = TemperatureComparison()
    private var comparisonValues: [String: Double] = [:]
    private var lastComparisons: [String: TemperatureComparison.Reading] = [:]
    private var comparisonSound = false
    var comparisonReference: TemperatureComparison.Reference {
        frameLock.lock(); defer { frameLock.unlock() }
        return comparison.reference
    }

    /// Which measurement range the camera is in. Set explicitly at startup:
    /// the camera keeps whatever it was last put in, and decoding a frame
    /// against the wrong range gives confidently wrong temperatures.
    var measurementRange: ThermalDecoder.Range = .normal

    /// Quarter turns applied to the temperature field before anything is
    /// measured, drawn or published. Not persisted: the mounting changes with
    /// the job, and a rotation carried over from last time is more surprising
    /// than useful.
    var rotation: ImageRotation = .none

    /// Follows objects that were marked sticky. Templates are seeded by the
    /// capture pipeline from whichever frame first sees the flag set.
    private let tracker = ObjectTracker()

    /// The frame as it is rendered: the sensor, turned.
    private var frameSize: (width: Int, height: Int) {
        rotation.size(width: ThermalCapture.width, height: ThermalCapture.imageHeight)
    }

    /// What dragging on the image creates.
    enum DragTool: Int { case area, line }
    var dragTool: DragTool = .area {
        didSet {
            imageView.dragCreatesLine = (dragTool == .line)
            updateGestureHint()
            syncToolbar()
        }
    }

    /// Read together under frameLock by the capture queue.
    private var areaMarkers = MeasurementMarkers.area
    private var lineMarkers = MeasurementMarkers.line

    func measurementMarkers(for kind: Measurement.Kind) -> MeasurementMarkers {
        frameLock.lock(); defer { frameLock.unlock() }
        return kind == .area ? areaMarkers : lineMarkers
    }

    private var imageView = ThermalImageView()
    private var statusLabel = NSTextField(labelWithString: "")
    private var minField = NSTextField()
    private var maxField = NSTextField()
    private var isoAboveField = NSTextField()
    private var isoBelowField = NSTextField()
    private let table = MeasurementTable()
    private var emissivityField = NSTextField()
    private var recordButton = NSButton()
    private var intervalButton = NSButton()
    private var intervalSecondsField = NSTextField()
    private var intervalMinutesField = NSTextField()
    private var csvToggle = NSButton()
    private var captureStatus = NSTextField(labelWithString: "")
    private var chartView = ChartView()

    // Toolbar controls, populated as the toolbar builds them.
    weak var toolbarTool: NSSegmentedControl?
    weak var toolbarPalette: NSPopUpButton?
    weak var toolbarPlot: NSPopUpButton?
    weak var toolbarMarkers: NSSegmentedControl?
    weak var toolbarRange: NSSegmentedControl?
    weak var toolbarNewSpots: NSButton?
    weak var toolbarVirtualCam: NSButton?
    weak var toolbarNUC: NSButton?
    private var nucButtons: [NSButton] = []
    private let nucInfo = NSTextField(labelWithString: "")
    private(set) var nucAdvice = NUCAdvice.off
    weak var toolbarRecord: NSButton?
    weak var toolbarTrack: NSButton?
    private var trackButton = NSButton()
    private var logButton = NSButton()
    private var logSecondsField = NSTextField()
    private var changeThresholdField = NSTextField()
    private var linePointsField = NSTextField()
    private var gestureHint = NSTextField(labelWithString: "")
    private var lineModeControl = NSSegmentedControl()
    private var workspace: NativeWorkspace?
    private let workspacePalette = NSPopUpButton()
    private let workspacePlot = NSPopUpButton()
    private let workspaceRange = NSSegmentedControl()
    private let workspaceMarkers = NSSegmentedControl()
    private let enginePicker = NSPopUpButton()
    private var profile: EmpiricalRadiometry?
    private var empirical = false
    private var collecting = false
    private var signalWindow = EmpiricalRadiometry.Window()
    private let workspaceHardwareRange = NSPopUpButton()
    private var workspaceVirtual = NSButton()
    private var workspaceChanges = NSButton()
    private var workspaceNoise = NSButton()
    private var workspaceDetail = NSButton()
    private var workspaceContrast = NSButton()
    /// Building workspace. Both values are guarded by frameLock.
    private var building = BuildingAnalysis()
    private var buildingActive = false
    private let buildingView = NSPopUpButton()
    private var buildingIndoor = NSTextField(), buildingOutdoor = NSTextField(), buildingHumidity = NSTextField()
    private var buildingLimit = NSTextField(), buildingStep = NSTextField()
    private var buildingIsotherms = NSButton()
    private let buildingResult = NSTextField(wrappingLabelWithString: "")
    private let workspaceUpscale = NSPopUpButton()
    private let comparisonPicker = NSPopUpButton()
    private var comparisonField = NSTextField()
    private var workspaceTools = NSSegmentedControl()
    private var quickVideo = NSButton()
    private var quickInterval = NSButton()
    private var quickLog = NSButton()

    /// Kept together under frameLock so calibration cannot mix two frames.
    private var snapshot: RadiometrySnapshot?
    private var referenceWindow = Calibration.Window()
    private var lastCalibrationTime = Date.distantPast

    /// Written on the capture queue, read on the main queue by the save
    /// actions and the interval timer, so both go through this lock.
    private let frameLock = NSLock()
    private var lastImage: CGImage?
    /// What `lastImage` was drawn from, to redraw a photo with a slower network.
    private var lastFrame: (frame: ThermalRenderer.Frame, rotation: ImageRotation)?
    private var lastTemps: [Double] = []
    private var lastResults: [(Measurement, MeasurementResult)] = []
    private var lastLogRow: [String: Double] = [:]

    /// The table shows live numbers, but reloading it at the full 25fps
    /// fights the user for the selection, so it is throttled.
    private var lastTableReload = Date.distantPast

    private var nucInProgress = false
    private(set) var isIRRunning = false
    /// Invalidates queued UI updates and a pending NUC when capture stops.
    private var captureGeneration = UUID() // protected by frameLock
    private let startsCapture: Bool

    init(startsCapture: Bool = true) {
        self.startsCapture = startsCapture
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0,
                                    width: ThermalViewController.contentWidth,
                                    height: ThermalViewController.contentHeight))
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        buildUI()
        if startsCapture { start() }
    }

    // MARK: - UI

    private func buildUI() {
        imageView.onAddSpot = { [weak self] x, y in
            self?.measurements.addSpot(x: x, y: y)
            self?.table.reloadData()
            self?.syncComparison()
        }
        imageView.onAddArea = { [weak self] x, y, w, h in
            self?.measurements.addArea(x: x, y: y, w: w, h: h)
            self?.table.reloadData()
            self?.syncComparison()
        }
        imageView.onAddLine = { [weak self] x, y, x2, y2 in
            self?.measurements.addLine(x: x, y: y, x2: x2, y2: y2)
            self?.table.reloadData()
            self?.syncComparison()
        }
        buildNativeWorkspace()
    }

    /// Single source of truth for geometry: every frame is derived from the
    /// current view size, so resizing cannot leave a control sitting on top of
    /// the video the way fixed frames did.
    override func viewDidLayout() {
        super.viewDidLayout()
        workspace?.frame = view.bounds
        workspace?.layoutSubtreeIfNeeded()
        layoutImageAndChart()
    }

    private func layoutImageAndChart() {
        guard let workspace else { return }
        let b = workspace.imageHost.bounds
        let mainW = b.width, free = b.height
        let chartH = min(workspace.mode == .analysis ? 420 : 170,
                         free * workspace.preferredChartFraction)
        // Analysis adds a docked history view without disabling the user's
        // inline plots or changing the plot placement restored in other modes.
        let placement: ChartPosition = workspace.mode == .analysis && (chartPosition == .off || chartPosition == .inline)
            ? .below : chartPosition
        switch placement {
        case .off, .inline:
            chartView.isHidden = true
            imageView.frame = b
        case .below:
            chartView.isHidden = false
            chartView.frame = NSRect(x: 0, y: 0, width: mainW, height: chartH)
            imageView.frame = NSRect(x: 0, y: chartH, width: mainW, height: free - chartH)
        case .above:
            chartView.isHidden = false
            imageView.frame = NSRect(x: 0, y: 0, width: mainW, height: free - chartH)
            chartView.frame = NSRect(x: 0, y: free - chartH, width: mainW, height: chartH)
        }
    }

    private func numberField(_ value: String, x: CGFloat, y: CGFloat, w: CGFloat,
                             action: Selector) -> NSTextField {
        let f = NSTextField(frame: NSRect(x: x, y: y, width: w, height: 22))
        f.stringValue = value
        f.alignment = .right
        f.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        f.target = self
        f.action = action
        // NSTextField only sends its action on Return. Typing a value and
        // clicking away left the setting untouched, which looked exactly like
        // the field being ignored -- so take the value as it is typed too.
        f.delegate = self
        return f
    }

    /// All controls reuse the existing actions and state. Moving between workspaces
    /// never replaces the measurement store, recorder, history or renderer.
    private func buildNativeWorkspace() {
        func text(_ title: String) -> NSTextField {
            let result = NSTextField(labelWithString: title)
            result.font = .systemFont(ofSize: 11)
            result.textColor = .secondaryLabelColor
            return result
        }
        func hint(_ title: String) -> NSTextField {
            let result = NSTextField(wrappingLabelWithString: title)
            result.font = .systemFont(ofSize: 10)
            result.textColor = .secondaryLabelColor
            return result
        }
        func button(_ title: String, _ action: Selector) -> NSButton {
            let result = NSButton(title: title, target: self, action: action)
            result.bezelStyle = .rounded
            result.font = .systemFont(ofSize: 11)
            return result
        }
        func betaButton(_ title: String, _ action: Selector) -> NSStackView {
            let control = button(title, action)
            control.toolTip = "\(title) (Beta)"
            control.setAccessibilityLabel("\(title) (Beta)")
            let badge = NSTextField(labelWithString: "BETA")
            badge.font = .boldSystemFont(ofSize: 9)
            badge.textColor = .systemOrange
            let group = NativeWorkspace.stack([control, badge], vertical: true)
            group.alignment = .centerX
            group.spacing = 1
            return group
        }
        func field(_ value: String, _ action: Selector, width: CGFloat = 55) -> NSTextField {
            let result = numberField(value, x: 0, y: 0, w: width, action: action)
            result.translatesAutoresizingMaskIntoConstraints = false
            result.widthAnchor.constraint(equalToConstant: width).isActive = true
            return result
        }
        func row(_ views: NSView...) -> NSStackView { NativeWorkspace.stack(views) }
        /// Same-sized controls across the whole card.
        func equalRow(_ views: NSView...) -> NSStackView {
            let result = NativeWorkspace.stack(views)
            result.distribution = .fillEqually
            return result
        }
        /// A name on the left, its control at the right edge.
        func setting(_ name: NSView, _ control: NSView...) -> NSStackView {
            let gap = NSView()
            gap.setContentHuggingPriority(.init(1), for: .horizontal)
            let result = NativeWorkspace.stack([name, gap] + control)
            result.distribution = .fill
            return result
        }
        func controlGroup(_ title: String, _ control: NSView) -> NSStackView {
            NativeWorkspace.stack([text(title), control])
        }

        workspacePalette.addItems(withTitles: Palette.allCases.map(\.displayName))
        workspacePalette.target = self
        workspacePalette.action = #selector(toolbarPaletteChanged(_:))
        workspacePalette.setAccessibilityLabel("Colour palette")
        workspacePlot.addItems(withTitles: ["Off", "Above image", "Below image", "On image"])
        workspacePlot.target = self
        workspacePlot.action = #selector(toolbarPlotChanged(_:))
        workspacePlot.toolTip = "On image: plots stay in photos, video and the virtual camera."
        workspacePlot.setAccessibilityLabel("Plot placement")
        workspaceRange.segmentCount = 2
        workspaceRange.setLabel("Auto", forSegment: 0)
        workspaceRange.setLabel("Manual", forSegment: 1)
        workspaceRange.trackingMode = .selectOne
        workspaceRange.target = self
        workspaceRange.action = #selector(toolbarRangeChanged(_:))
        workspaceMarkers.segmentCount = 3
        workspaceMarkers.trackingMode = .selectAny
        for (i, title) in ["Max", "Min", "Centre"].enumerated() {
            workspaceMarkers.setLabel(title, forSegment: i)
        }
        workspaceMarkers.target = self
        workspaceMarkers.action = #selector(toolbarMarkersChanged(_:))

        minField = field(String(format: "%.1f", manualMin), #selector(rangeFieldChanged(_:)))
        maxField = field(String(format: "%.1f", manualMax), #selector(rangeFieldChanged(_:)))
        isoAboveField = field("", #selector(isothermChanged(_:)))
        isoBelowField = field("", #selector(isothermChanged(_:)))
        isoAboveField.placeholderString = "off"
        isoBelowField.placeholderString = "off"
        minField.setAccessibilityLabel("Colour scale minimum Celsius")
        maxField.setAccessibilityLabel("Colour scale maximum Celsius")
        isoAboveField.setAccessibilityLabel("Highlight above Celsius")
        isoBelowField.setAccessibilityLabel("Highlight below Celsius")
        changeThresholdField = field("2.0", #selector(changeThresholdChanged(_:)))
        changeThresholdField.setAccessibilityLabel("Change threshold Celsius")
        workspaceChanges = NSButton(checkboxWithTitle: "New changes", target: self,
                                    action: #selector(toggleChangeDetection(_:)))
        workspaceChanges.font = .systemFont(ofSize: 11)
        workspaceNoise = NSButton(checkboxWithTitle: "Reduce noise", target: self,
                                  action: #selector(toggleNoiseReduction(_:)))
        workspaceNoise.toolTip = "Averages still parts of the picture over time. Temperatures are not changed."
        workspaceDetail = NSButton(checkboxWithTitle: "Enhance detail", target: self,
                                   action: #selector(toggleDetail(_:)))
        workspaceDetail.toolTip = "Raises local contrast. Colours then differ slightly from the scale; temperatures are not changed."
        workspaceContrast = NSButton(checkboxWithTitle: "Auto contrast", target: self,
                                     action: #selector(toggleAutoContrast(_:)))
        workspaceContrast.toolTip = "Gives more colours to the temperatures that fill most of the picture. The scale bar shows what each colour means; temperatures are not changed."
        for box in [workspaceNoise, workspaceDetail, workspaceContrast] { box.font = .systemFont(ofSize: 11) }
        workspaceUpscale.addItems(withTitles: SuperResolution.Network.allCases.map(\.menuTitle))
        // validateMenuItem ticks by tag, here as in the View menu.
        for (index, item) in workspaceUpscale.itemArray.enumerated() { item.tag = index }
        workspaceUpscale.target = self
        workspaceUpscale.action = #selector(selectUpscaling(_:))
        workspaceUpscale.setAccessibilityLabel("AI upscaling network")
        workspaceUpscale.toolTip = "Draws the picture at twice the resolution. The added detail is a guess; temperatures are not changed."
        upscaler.onMessage = { [weak self] in self?.setCaptureStatus($0); self?.syncWorkspace() }
        let displayTop = row(controlGroup("Palette", workspacePalette),
                             controlGroup("Plots", workspacePlot), workspaceMarkers)
        let displayBottom = row(workspaceRange, minField, text("—"), maxField, text("°C"),
                                text("Hot >"), isoAboveField, text("Cold <"), isoBelowField)
        displayTop.spacing = 12
        displayBottom.spacing = 5

        workspaceTools = NSSegmentedControl(labels: ["Area", "Line"], trackingMode: .selectOne,
                                             target: self, action: #selector(toolbarToolChanged(_:)))
        // Click always places a point; a drag uses the selected area/line tool.
        nucButtons = [button("NUC", #selector(runNUC(_:))), button("NUC", #selector(runNUC(_:)))]
        nucInfo.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        let toolViews: [NSView] = [
            text("MEASURE"),
            hint("Click: point\nDrag: tool"),
            workspaceTools,
            button("↺ IR", #selector(rotateLeft(_:))),
            button("↻ IR", #selector(rotateRight(_:))),
            button("Reset IR", #selector(resetRotation(_:))),
            nucButtons[0],
            betaButton("IR + RGB", #selector(showRGBAlignment(_:))),
            betaButton("Plane", #selector(showPlaneAlignment(_:)))
        ]
        workspaceTools.setWidth(30, forSegment: 0)
        workspaceTools.setWidth(30, forSegment: 1)
        workspaceTools.controlSize = .small

        table.dataSource = self
        table.delegate = self
        table.rowHeight = 25
        table.style = .inset
        table.intercellSpacing.width = 3 // six columns in the narrow inspector
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        for (id, title, width) in [("name", "Object", 44.0), ("min", "Min", 38.0),
                                    ("avg", "Avg", 38.0), ("max", "Max", 38.0),
                                    ("delta", "ΔT", 38.0), ("emis", "ε", 30.0)] {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            column.title = title
            column.width = width
            table.addTableColumn(column)
        }
        table.embed()
        trackButton = button("Stick to object", #selector(toggleTrackSelected(_:)))
        trackButton.toolTip = "Track the selected point, area or line as the camera or object moves."
        let areaControls = MeasurementMarkerControls(name: "Area", defaults: areaMarkers)
        let lineControls = MeasurementMarkerControls(name: "Line", defaults: lineMarkers)
        areaControls.onChange = { [weak self] options in
            guard let self = self else { return }
            self.frameLock.lock(); self.areaMarkers = options; self.frameLock.unlock()
        }
        lineControls.onChange = { [weak self] options in
            guard let self = self else { return }
            self.frameLock.lock()
            self.lineMarkers.maxCount = options.maxCount
            self.lineMarkers.minCount = options.minCount
            self.frameLock.unlock()
        }
        linePointsField = field("3", #selector(linePointsChanged(_:)), width: 34)
        linePointsField.setAccessibilityLabel("Number of line average or median crossings")
        linePointsField.toolTip = "Maximum crossing markers, 1–20. Independent of Max and Min."
        linePointsField.isEnabled = false
        lineModeControl = NSSegmentedControl(labels: ["Off", "Avg", "Med"],
                                              trackingMode: .selectOne, target: self,
                                              action: #selector(lineModeChanged(_:)))
        lineModeControl.selectedSegment = 0
        lineModeControl.toolTip = "Optional crossings of the line's average or median."
        emissivityField = field("", #selector(applyEmissivity(_:)), width: 58)
        emissivityField.placeholderString = "global"
        emissivityField.setAccessibilityLabel("Selected object emissivity, empty uses global")
        let measurementCard = WorkspaceCard("Measurements", collapsed: false, views: [
            table.container,
            equalRow(trackButton, button("Unstick all", #selector(stopAllTracking(_:)))),
            equalRow(button("Remove", #selector(removeMeasurement(_:))),
                     button("Clear all", #selector(clearMeasurements(_:)))),
            setting(text("Emissivity ε"), emissivityField, button("Apply", #selector(applyEmissivity(_:)))),
            hint("Click = point · drag = area/line · Shift switches the drag tool.")
        ])
        let markerCard = WorkspaceCard("Area & line markers", collapsed: true, views: [
            setting(text("Area"), areaControls),
            setting(text("Line"), lineControls),
            setting(text("Line crossings"), lineModeControl, linePointsField),
            hint("Counts apply to each area / line. Fewer distinct features = fewer points.")
        ])
        workspaceHardwareRange.addItems(withTitles: ["Normal  −20…120 °C", "High  −20…450 °C"])
        workspaceHardwareRange.target = self
        workspaceHardwareRange.action = #selector(workspaceHardwareRangeChanged(_:))
        enginePicker.addItems(withTitles: ["Standard engine", "Empirical · Experimental"])
        enginePicker.target = self
        enginePicker.action = #selector(selectEngine(_:))
        let cameraCard = WorkspaceCard("Sensor & temperature", collapsed: false, views: [
            workspaceHardwareRange,
            enginePicker,
            button("Build five-point profile…", #selector(buildProfile(_:))),
            equalRow(nucButtons[1],
                     button("1 reference", #selector(calibrateTemperature(_:))),
                     button("2 references", #selector(calibrateTwoPoint(_:)))),
            nucInfo,
            button("Reset calibration for this range", #selector(resetCalibration(_:))),
            hint("NUC evens out pixels. Temperature calibration uses a known reference.")
        ])
        let pictureCard = WorkspaceCard("Picture", collapsed: false, views: [
            equalRow(workspaceNoise, workspaceDetail),
            workspaceContrast,
            setting(text("AI upscale ×2"), workspaceUpscale)
        ])
        comparisonPicker.target = self
        comparisonPicker.action = #selector(comparisonChanged(_:))
        comparisonPicker.setAccessibilityLabel("Temperature comparison reference")
        comparisonField = field("5.0", #selector(comparisonLimitChanged(_:)))
        comparisonField.setAccessibilityLabel("Temperature difference alarm limit Celsius")
        let comparisonSoundBox = NSButton(checkboxWithTitle: "Sound", target: self,
                                          action: #selector(toggleComparisonSound(_:)))
        comparisonSoundBox.font = .systemFont(ofSize: 11)
        let comparisonCard = WorkspaceCard("Compare ΔT", collapsed: true, views: [
            setting(workspaceChanges, changeThresholdField, text("Δ°C")),
            comparisonPicker,
            button("Save current as baseline", #selector(saveComparisonBaseline(_:))),
            row(text("Alarm at ±"), comparisonField, text("°C"), comparisonSoundBox),
            hint("Points compare their average, areas and lines their maximum. The alarm starts after 1 second.")
        ])
        buildingView.addItems(withTitles: BuildingAnalysis.View.allCases.map(\.title))
        buildingView.target = self
        buildingView.action = #selector(buildingChanged(_:))
        buildingView.setAccessibilityLabel("Building analysis view")
        buildingIndoor = field("", #selector(buildingChanged(_:)), width: 44)
        buildingOutdoor = field("", #selector(buildingChanged(_:)), width: 44)
        buildingHumidity = field("", #selector(buildingChanged(_:)), width: 44)
        buildingLimit = field("0.72", #selector(buildingChanged(_:)), width: 44)
        buildingStep = field("1.0", #selector(buildingChanged(_:)), width: 44)
        buildingIndoor.setAccessibilityLabel("Indoor air temperature Celsius")
        buildingOutdoor.setAccessibilityLabel("Outdoor air temperature Celsius")
        buildingHumidity.setAccessibilityLabel("Indoor relative humidity percent")
        buildingLimit.setAccessibilityLabel("Lowest acceptable fRsi")
        buildingStep.setAccessibilityLabel("Isotherm spacing Celsius")
        buildingIsotherms = NSButton(checkboxWithTitle: "Isotherms every", target: self,
                                     action: #selector(buildingChanged(_:)))
        buildingIsotherms.font = .systemFont(ofSize: 11)
        buildingResult.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        buildingResult.preferredMaxLayoutWidth = 280
        let buildingCard = WorkspaceCard("Thermal bridges · buildings only", views: [
            hint("For walls, ceilings and corners, seen from inside\na heated room in winter. Not for electronics."),
            buildingView,
            row(text("Indoor"), buildingIndoor, text("°C   Outdoor"), buildingOutdoor, text("°C")),
            row(text("Humidity"), buildingHumidity, text("%   fRsi limit"), buildingLimit),
            row(buildingIsotherms, buildingStep, text("°C")),
            buildingResult,
            hint("Calibrate first. Ignore glass, bare metal and\nreflections. This finds places to check; it is not\nan energy audit.")
        ])
        workspaceVirtual = NSButton(checkboxWithTitle: "Publish virtual camera", target: self,
                                    action: #selector(toggleVirtualCamera(_:)))
        let sharingCard = WorkspaceCard("Sharing", collapsed: true, views: [
            workspaceVirtual,
            button("Install / manage extension…", #selector(workspaceManageExtension(_:))),
            hint("Measurements and on-image plots are included in the shared frame.")
        ])

        csvToggle = NSButton(checkboxWithTitle: "+ temperature matrix CSV", target: self,
                             action: #selector(toggleCSV(_:)))
        csvToggle.state = recorder.savesCSV ? .on : .off
        csvToggle.font = .systemFont(ofSize: 11)
        let photoCard = WorkspaceCard("Photo", views: [
            csvToggle,
            button("Save photo  ⌘S", #selector(savePhoto(_:))),
            button("Open output folder", #selector(openOutputFolder(_:)))
        ])
        recordButton = button("Record video", #selector(toggleVideo(_:)))
        let videoCard = WorkspaceCard("Video", views: [
            hint("H.264 MOV · includes measurements\nand plots placed on the image"),
            recordButton,
            hint("CSV log can run alongside video.")
        ])
        intervalSecondsField = field("10", #selector(noop(_:)), width: 44)
        intervalMinutesField = field("5", #selector(noop(_:)), width: 44)
        intervalSecondsField.setAccessibilityLabel("Time-lapse interval seconds")
        intervalMinutesField.setAccessibilityLabel("Time-lapse duration minutes")
        intervalButton = button("Start time-lapse", #selector(toggleInterval(_:)))
        let intervalCard = WorkspaceCard("Time-lapse", views: [
            row(text("Every"), intervalSecondsField, text("s · for"), intervalMinutesField, text("min")),
            intervalButton,
            hint("PNG + CSV when the photo matrix option is enabled.")
        ])
        logSecondsField = field("1", #selector(noop(_:)), width: 44)
        logSecondsField.setAccessibilityLabel("CSV log interval seconds")
        logButton = button("Start CSV log", #selector(toggleLog(_:)))
        let logCard = WorkspaceCard("Measurement log", views: [
            row(text("Sample every"), logSecondsField, text("s")),
            logButton,
            hint("Markers and objects over time.\nSeparate from the full pixel matrix.")
        ])
        quickVideo = button("Record video", #selector(toggleVideo(_:)))
        quickInterval = button("Start time-lapse", #selector(toggleInterval(_:)))
        quickLog = button("Start CSV log", #selector(toggleLog(_:)))
        let workspace = NativeWorkspace(tools: toolViews, display: [displayTop, displayBottom],
                                        sidebar: [measurementCard, cameraCard, pictureCard, markerCard, comparisonCard, sharingCard],
                                        building: buildingCard,
                                        capture: [photoCard, videoCard, intervalCard, logCard],
                                        quickCapture: [text("CAPTURE"), button("Save photo", #selector(savePhoto(_:))),
                                                       quickVideo, quickInterval, quickLog,
                                                       button("Output folder", #selector(openOutputFolder(_:)))],
                                        status: statusLabel, captureStatus: captureStatus)
        self.workspace = workspace
        showNUC(.off)
        table.onHeightChanged = { [weak workspace] in workspace?.needsLayout = true }
        syncComparison()
        workspace.irPower.target = self
        workspace.irPower.action = #selector(toggleIRCamera(_:))
        workspace.imageHost.addSubview(imageView)
        workspace.imageHost.addSubview(chartView)
        workspace.onModeChanged = { [weak self] in self?.updateBuilding() }
        workspace.onLayoutChanged = { [weak self] in self?.layoutImageAndChart() }
        view.addSubview(workspace)
        syncWorkspace()
        updateRangeEnabled()
    }

    func syncWorkspace() {
        guard workspace != nil else { return }
        workspace?.irPower.title = isIRRunning ? "IR ON · Stop" : "IR OFF · Start"
        workspace?.irPower.toolTip = isIRRunning
            ? "Stop IR capture, video, time-lapse and CSV logging"
            : "Start the thermal camera"
        workspacePalette.selectItem(at: palette.rawValue)
        workspacePlot.selectItem(at: chartPosition.rawValue)
        workspaceRange.selectedSegment = manualRange ? 1 : 0
        workspaceMarkers.setSelected(showMax, forSegment: 0)
        workspaceMarkers.setSelected(showMin, forSegment: 1)
        workspaceMarkers.setSelected(showCentre, forSegment: 2)
        workspaceTools.selectedSegment = dragTool.rawValue
        workspaceChanges.state = detectChanges ? .on : .off
        workspaceNoise.state = reducesNoise ? .on : .off
        workspaceDetail.state = enhancesDetail ? .on : .off
        workspaceContrast.state = autoContrast ? .on : .off
        workspaceUpscale.selectItem(at: upscaling.rawValue)
        workspaceVirtual.state = publishToVirtualCam ? .on : .off
        workspaceHardwareRange.selectItem(at: measurementRange == .high ? 1 : 0)
        minField.isEnabled = manualRange
        maxField.isEnabled = manualRange
        quickVideo.title = recorder.isRecordingVideo ? "Stop video" : "Record video"
        quickInterval.title = recorder.isRunningInterval ? "Stop time-lapse" : "Start time-lapse"
        quickLog.title = recorder.isLogging ? "Stop CSV log" : "Start CSV log"
    }

    @objc private func workspaceHardwareRangeChanged(_ sender: NSPopUpButton) {
        let item = NSMenuItem()
        item.tag = sender.indexOfSelectedItem
        selectRange(item)
    }

    @objc private func workspaceManageExtension(_ sender: Any?) {
        (NSApp.delegate as? AppDelegate)?.showExtensionInstaller(sender)
    }

    @objc func showRGBAlignment(_ sender: Any?) {
        if rgbPanel == nil {
            rgbPanel = RGBAlignmentPanel(camera: rgbCamera,
                irRotation: { [weak self] in self?.rotation ?? .none },
                setIRRotation: { [weak self] in self?.setRotation($0) })
        }
        rgbPanel?.showWindow(sender)
        rgbPanel?.window?.makeKeyAndOrderFront(nil)
    }

    @objc func showPlaneAlignment(_ sender: Any?) {
        showRGBAlignment(sender)
        rgbPanel?.showPlaneCalibration(sender)
    }

    /// Spells out what the current tool does, so the mode is never a guess.
    private func updateGestureHint() {
        gestureHint.stringValue = dragTool == .area
            ? "Click = spot · drag = area · \u{21E7}shift-drag = line"
            : "Click = spot · drag = line · \u{21E7}shift-drag = area"
    }

    @objc func selectDragTool(_ sender: NSMenuItem) {
        dragTool = DragTool(rawValue: sender.tag) ?? .area
    }

    func updateRangeEnabled() {
        minField.isEnabled = manualRange
        maxField.isEnabled = manualRange
    }

    // MARK: - Capture pipeline

    @objc func toggleIRCamera(_ sender: Any?) {
        if isIRRunning { stopIRCamera() } else { start() }
    }

    private func isCurrentCapture(_ generation: UUID) -> Bool {
        frameLock.lock(); defer { frameLock.unlock() }
        return captureGeneration == generation
    }

    private func closeShutter(using control: UVCControl, for generation: UUID) -> Bool {
        frameLock.lock(); defer { frameLock.unlock() }
        guard captureGeneration == generation else { return false }
        do { try control.send(UVCControl.cmdShutterClose) } catch { return false }
        return true
    }

    /// Release the physical input and discard live values; measurement
    /// objects, palette and calibration remain available for the next run.
    func stopIRCamera() {
        frameLock.lock(); captureGeneration = UUID(); frameLock.unlock()
        isIRRunning = false
        cameraControl = nil
        capture.onFrame = nil // drains in-flight rendering before state is cleared
        discardProfile()
        capture.stop()
        calibration.clearReference()
        nucInProgress = false
        rgbCamera.cancelMotion()
        rgbCamera.clearIRSnapshot()
        recorder.stopLog()
        recorder.stopInterval()
        if recorder.isRecordingVideo { toggleVideo(nil) }
        intervalButton.title = "Start time-lapse"
        logButton.title = "Start CSV log"
        frameLock.lock()
        lastImage = nil
        lastFrame = nil
        lastTemps = []
        lastResults = []
        lastLogRow = [:]
        clearComparisonReadings()
        referenceWindow = Calibration.Window()
        snapshot = nil
        lastCalibrationTime = .distantPast
        frameLock.unlock()
        history.clear()
        chartView.series = []
        tracker.stopAll()
        changeDetector.reset()
        enhancer.reset()
        imageView.image = nil
        imageView.emptyMessage = "IR camera is OFF — click IR OFF · Start above"
        table.reloadData()
        virtualCam.clear()
        setStatus("IR camera OFF · capture and live measurements stopped")
        showNUC(.off)
        syncToolbar()
    }

    private func start() {
        guard !isIRRunning, !requestingCameraPermission else { return }
        let generation = UUID()
        frameLock.lock()
        captureGeneration = generation
        frameLock.unlock()
        imageView.emptyMessage = "Starting IR camera…"
        if AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined {
            requestingCameraPermission = true
            AVCaptureDevice.requestAccess(for: .video) { [weak self] _ in
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.requestingCameraPermission = false
                    if self.isCurrentCapture(generation) { self.start() }
                }
            }
            return
        }
        guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else {
            let message = "Allow camera access in System Settings → Privacy & Security → Camera."
            imageView.emptyMessage = message
            setStatus(message)
            return
        }
        let device: (camera: AVCaptureDevice, control: UVCControl)
        do {
            device = try ThermalCapture.findDevice()
        } catch {
            imageView.emptyMessage = error.localizedDescription
            setStatus(error.localizedDescription)
            return
        }
        // Put the sensor in raw mode and commit sane radiometric parameters.
        // saveParameters is what makes these actually stick; without it
        // emissivity sits at a bogus default and the temperature table comes
        // out full of NaN.
        do {
            let ids = device.control.device.usbIDs
            calibration.selectDevice(model: String(format: "%04x:%04x", ids.vendor, ids.product),
                                     serial: try device.control.serialNumber())
            try device.control.send(UVCControl.cmdRawMode)
            try applyRange(using: device.control)
            try device.control.applyParameters(emissivity: 0.95, distanceMeters: 1,
                                               airTemp: 20, reflectedTemp: 20)
        } catch {
            imageView.emptyMessage = "USB setup failed — reconnect the camera and retry"
            setStatus("USB setup failed: \(error.localizedDescription)")
            return
        }

        do {
            try capture.start(device: device.camera)
            cameraControl = device.control
            isIRRunning = true
            syncToolbar()
            runNUC(nil)
        } catch {
            stopIRCamera()
            imageView.emptyMessage = "IR unavailable — connect camera and click Start"
            setStatus(error.localizedDescription)
        }

    }

    /// Puts the camera into the selected range and points the calibration at
    /// that range's saved offset.
    private func applyRange(using control: UVCControl) throws {
        try control.send(measurementRange == .high
                            ? UVCControl.cmdRangeHigh : UVCControl.cmdRangeNormal)
        calibration.range = measurementRange
        // The camera restabilises after a range change; upstream waits up to
        // 20s for it. Frames arriving before it settles are not meaningful.
        Thread.sleep(forTimeInterval: 3)
    }

    /// Puts scale, bias and the shutter offset for this range back to their
    /// starting values. Needed because a bad calibration is otherwise sticky:
    /// it is stored, reloaded on launch, and there was no way out of it.
    @objc func resetCalibration(_ sender: Any?) {
        guard !empirical else { setStatus("Choose Standard to adjust standard calibration."); return }
        capture.betweenFrames { calibration.resetToDefaults() }
        invalidateBaseline()
        setStatus(String(format: "Calibration for this range reset to defaults "
                         + "(scale %.3f, offset %.1f). Calibrate again when ready.",
                         calibration.scale, calibration.shutterOffset))
    }

    private var canSwitchEngine: Bool {
        !nucInProgress && !recorder.isRecordingVideo && !recorder.isRunningInterval && !recorder.isLogging
    }

    // Called after draining the capture queue. Profiles belong to one NUC cycle.
    private func discardProfile() {
        if empirical { resetEngineReadings() }
        profile = nil
        empirical = false
        enginePicker.selectItem(at: 0)
    }

    private func resetEngineReadings() {
        clearReadings()
        invalidateBaseline()
        history.clear()
        chartView.series = []
        changeDetector.reset()
        tracker.stopAll()
        enhancer.reset()
        virtualCam.clear()
        imageView.image = nil
        table.reloadData()
        frameLock.lock()
        snapshot = nil
        frameLock.unlock()
    }

    private func activateEngine(_ useProfile: Bool, replacing candidate: EmpiricalRadiometry? = nil) {
        capture.onFrame = nil
        if let candidate { profile = candidate }
        frameLock.lock()
        captureGeneration = UUID()
        let generation = captureGeneration
        frameLock.unlock()
        empirical = useProfile
        enginePicker.selectItem(at: empirical ? 1 : 0)
        resetEngineReadings()
        capture.onFrame = { [weak self] raw in self?.handle(raw: raw, generation: generation) }
        setStatus(empirical ? "Experimental profile active · same material only · ε overrides unavailable"
                            : "Standard engine active")
    }

    @objc func selectEngine(_ sender: Any) {
        let wanted = ((sender as? NSMenuItem)?.tag ?? enginePicker.indexOfSelectedItem) == 1
        enginePicker.selectItem(at: empirical ? 1 : 0)
        guard wanted != empirical else { return }
        guard canSwitchEngine else { setStatus("Finish NUC and stop recording or logging first."); return }
        if wanted && profile == nil { buildProfile(sender); return }
        activateEngine(wanted)
    }

    @objc func buildProfile(_ sender: Any?) {
        guard isIRRunning, canSwitchEngine, calibration.reference != nil else {
            setStatus("Start IR, complete NUC and stop recording or logging first.")
            return
        }
        guard let shutterFPA = calibration.referenceFPA, shutterFPA.isFinite else {
            setCaptureStatus("No shutter temperature. Repeat NUC before building a profile.")
            return
        }
        let generation = captureGeneration
        let prompts = ["Cold limit of the intended span", "Middle temperature",
                       "Hot limit of the intended span", "Check between cold and middle",
                       "Check between middle and hot"]
        var points: [EmpiricalRadiometry.Point] = []
        capture.betweenFrames { collecting = true }
        defer { capture.betweenFrames { collecting = false } }
        var problem = ""
        var previousInput = ""
        while points.count < prompts.count {
            let index = points.count
            capture.betweenFrames { signalWindow = EmpiricalRadiometry.Window() }
            let alert = NSAlert()
            alert.messageText = "Experimental · \(index + 1)/5 · \(prompts[index])"
            var hint = "Use the same matte material, distance and surroundings. Fill the centre with a uniform target. Enter the independently measured surface temperature in °C and hold still for 15 frames."
            if index < 3 {
                hint += "\n\nSeparate anchors by at least 6°C. NUC, range change or camera stop discards the profile. Custom emissivity is unavailable."
            } else {
                let a = points[index - 3].celsius, b = points[index - 2].celsius
                hint += String(format: "\n\nUse a separate target near %.1f°C. Enter its measured value, not the suggested midpoint.", (a + b) / 2)
            }
            alert.informativeText = problem.isEmpty ? hint : problem + "\n\n" + hint
            let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 120, height: 24))
            field.stringValue = previousInput
            alert.accessoryView = field
            alert.window.initialFirstResponder = field
            alert.addButton(withTitle: "Use reading")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            guard isCurrentCapture(generation), canSwitchEngine else {
                setCaptureStatus("Profile cancelled. Camera or recording state changed.")
                return
            }
            previousInput = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let value = Double(previousInput.replacingOccurrences(of: ",", with: ".")), value.isFinite else {
                problem = "Enter a numeric temperature."
                continue
            }
            var point: EmpiricalRadiometry.Point?
            capture.betweenFrames {
                point = signalWindow.sample(at: ProcessInfo.processInfo.systemUptime, celsius: value)
            }
            guard let point else {
                problem = "No stable 9×9 sample. Avoid edges, saturation and movement. Wait at least one second and retry."
                continue
            }
            do {
                let next = points + [point]
                if next.count == prompts.count {
                    let fit = try EmpiricalRadiometry(validating: next, high: measurementRange == .high,
                                                      referenceFPA: shutterFPA)
                    activateEngine(true, replacing: fit)
                    setCaptureStatus(String(format: "Empirical · lower check %+.2f°C · upper check %+.2f°C · same material only",
                                            fit.checkErrors[0], fit.checkErrors[1]))
                    return
                }
                try EmpiricalRadiometry.validate(next, high: measurementRange == .high, referenceFPA: shutterFPA)
                points = next
                problem = ""
                previousInput = ""
            } catch {
                problem = error.localizedDescription
            }
        }
    }

    @objc func verifyProfile(_ sender: Any?) {
        guard empirical, let fit = profile, isIRRunning, canSwitchEngine else { return }
        let generation = captureGeneration
        let alert = NSAlert()
        alert.messageText = "Verify empirical profile"
        alert.informativeText = "Hold a uniform reference within the calibrated span at the centre for at least one second. Enter its independently measured surface temperature (°C).\n\nThis does not change the fit. An error above 2°C discards the profile and restores Standard."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 120, height: 24))
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: "Check")
        alert.addButton(withTitle: "Cancel")
        capture.betweenFrames {
            signalWindow = EmpiricalRadiometry.Window()
            collecting = true
        }
        defer { capture.betweenFrames { collecting = false } }
        guard alert.runModal() == .alertFirstButtonReturn,
              isCurrentCapture(generation), canSwitchEngine else { return }
        let report = NSAlert()
        report.messageText = "No verification result"
        do {
            let input = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let known = Double(input.replacingOccurrences(of: ",", with: ".")), known.isFinite else {
                throw EmpiricalRadiometry.Problem("Enter a numeric reference temperature.")
            }
            var point: EmpiricalRadiometry.Point?
            capture.betweenFrames {
                point = signalWindow.sample(at: ProcessInfo.processInfo.systemUptime, celsius: known)
            }
            guard let point else {
                throw EmpiricalRadiometry.Problem("No stable 9×9 sample. Hold the target steady and retry.")
            }
            let delta = try fit.verificationError(for: point)
            let failed = abs(delta) > 2
            report.messageText = failed ? "Profile discarded · Standard restored" : "Reference check passed"
            report.informativeText = String(format: "Reference %.2f°C · measured %.2f°C · error %+.2f°C",
                                            known, known + delta, delta)
            if failed {
                activateEngine(false)
                profile = nil
                report.informativeText += "\nCheck the setup and build a new profile."
            }
        } catch {
            report.informativeText = error.localizedDescription
        }
        report.runModal()
    }

    @objc func selectRange(_ sender: NSMenuItem) {
        defer { syncWorkspace() }
        let wanted: ThermalDecoder.Range = sender.tag == 1 ? .high : .normal
        guard !nucInProgress, wanted != measurementRange, !empirical || canSwitchEngine else {
            if empirical && !canSwitchEngine { setStatus("Stop recording or logging before changing range.") }
            return
        }
        let old = measurementRange
        capture.onFrame = nil
        discardProfile()
        measurementRange = wanted
        changeDetector.reset()
        enhancer.reset()
        invalidateBaseline()
        guard let cameraControl else {
            calibration.range = wanted
            return
        }
        do {
            try applyRange(using: cameraControl)
            runNUC(nil)
        } catch {
            measurementRange = old
            stopIRCamera()
            setStatus("Could not switch range: \(error.localizedDescription). Restart IR.")
        }
    }

    private func handle(raw: [UInt16], generation: UUID) {
        guard !nucInProgress else { return }
        guard raw.count == ThermalCapture.width * ThermalCapture.fullHeight else {
            if collecting { signalWindow = EmpiricalRadiometry.Window() }
            rejectTemperatureFrame(generation: generation)
            return
        }
        let tStart = CFAbsoluteTimeGetCurrent()
        Profile.shared.frameArrived()
        let W = ThermalCapture.width, H = ThermalCapture.imageHeight
        let meta = ThermalDecoder.metadata(from: raw)
        let turn = rotation
        var diagnostic = RadiometrySnapshot(raw: raw, calibration: calibration, rotation: turn.rawValue)
        if empirical { diagnostic.empiricalPoints = profile?.points }
        // Retain failed frames for troubleshooting without replacing a good
        // snapshot with a half-processed frame during normal rendering.
        defer {
            if diagnostic.centreC == nil {
                frameLock.lock(); snapshot = diagnostic; frameLock.unlock()
            }
        }
        guard calibration.reference != nil else {
            if measurementRange == .high {
                rejectTemperatureFrame(generation: generation, preview: raw,
                    reason: "Hi preview · Repeat NUC (⌘R) to restore temperature readings.")
            }
            return
        }
        if let message = meta.parameterError {
            if collecting { signalWindow = EmpiricalRadiometry.Window() }
            rejectTemperatureFrame(generation: generation, preview: raw, reason: message + " Reconnect and retry.")
            return
        }
        guard raw.prefix(W * H).allSatisfy({ $0 < ThermalDecoder.tableSize }),
              meta.fpaRaw > 0, meta.fpaRaw < 16384,
              meta.cal00 > 0, meta.cal00 < Double(ThermalDecoder.tableSize) else {
            if collecting { signalWindow = EmpiricalRadiometry.Window() }
            rejectTemperatureFrame(generation: generation, preview: raw)
            return
        }
        let (fw, fh) = turn.size(width: W, height: H)
        let centerIndex = (fh / 2) * fw + fw / 2
        let smoothed: [Double]
        let temps: [Double]
        var displayCounts: [Double]?
        var displayTemperatures: [Double]?
        var missing = 0
        var signals: [Double] = []
        if empirical || collecting {
            guard let signed = calibration.empiricalSignal(raw) else {
                rejectTemperatureFrame(generation: generation, reason: "Missing shutter reference. Repeat NUC.")
                return
            }
            signals = turn.apply(signed, width: W, height: H)
            if collecting {
                signalWindow.observe(signals, width: fw, height: fh, time: capture.frameArrivalTime, fpa: meta.fpaC)
            }
        }
        if empirical {
            smoothed = signals
            guard let decoded = profile?.decode(signals, fpa: meta.fpaC) else {
                rejectTemperatureFrame(generation: generation,
                    reason: "Sensor drift exceeds 1°C. Stabilise, repeat NUC and rebuild the profile.")
                return
            }
            missing = decoded.missing
            guard missing < signals.count else {
                rejectTemperatureFrame(generation: generation,
                    reason: "No pixels inside the empirical span. Re-aim or choose Standard.")
                return
            }
            temps = decoded.temperatures
        } else {
            var corrected = calibration.applyCorrection(raw, meta: meta)
            calibration.repairDeadPixels(&corrected)
            let clipped = corrected.map { UInt16(max(0, min(Double(ThermalDecoder.tableSize - 1), $0.rounded()))) }
            smoothed = turn.apply(ThermalProcessor.smooth(clipped, width: W, height: H), width: W, height: H)
            guard let table = ThermalDecoder.temperatureTable(
                meta: meta, shutterOffset: calibration.shutterOffset,
                range: measurementRange, scale: calibration.scale, bias: calibration.bias) else {
                rejectTemperatureFrame(generation: generation, preview: raw)
                return
            }
            temps = lookup(smoothed, in: table)
            guard temps.allSatisfy({ $0.isFinite }) else {
                rejectTemperatureFrame(generation: generation, preview: raw)
                return
            }
            if let pattern = calibration.shutterColumnPattern,
               let filtered = ThermalProcessor.reducingColumnBanding(corrected, pattern: pattern,
                                                                    width: W, height: H) {
                let counts = turn.apply(ThermalProcessor.smoothSignal(filtered, width: W, height: H),
                                        width: W, height: H)
                displayCounts = counts
            }
            if measurementRange == .high {
                let filtered = enhancer.process(displayCounts ?? smoothed, width: fw, height: fh,
                                                domain: .highCounts)
                displayCounts = filtered
                let display = lookup(filtered, in: table)
                displayTemperatures = display.allSatisfy(\.isFinite) ? display : temps
            }
        }
        if measurementRange == .high, !empirical, !calibration.hasTwoPoint {
            frameLock.lock()
            diagnostic.centreCount = smoothed[centerIndex]
            referenceWindow.append(Calibration.Sample(raw: smoothed[centerIndex], meta: meta),
                                   temperature: temps[centerIndex], time: capture.frameArrivalTime)
            lastCalibrationTime = Date()
            frameLock.unlock()
            let image = renderHighPreview(displayCounts ?? smoothed, width: fw, height: fh,
                                          note: "HI PREVIEW · CALIBRATE WITH TWO REFERENCES")
            showTemperatureUnavailable(image, generation: generation, rotation: turn,
                reason: "High range preview · Use 2 references to enable temperatures.",
                resetReferenceWindow: false)
            return
        }
        let complete = missing == 0
        let centreValid = temps[centerIndex].isFinite
        if complete {
            rgbCamera.observeMotion(temperatures: temps, rotation: turn, arrival: capture.frameArrivalTime)
        } else {
            rgbCamera.clearIRSnapshot()
        }

        let extremes = ThermalProcessor.extremes(temps)

        // Objects with their own emissivity need their own table; build one
        // per distinct value rather than per object.
        var perEmissivity: [Double: [Double]] = [:]
        let items = measurements.items
        for m in items {
            guard !empirical, let e = m.emissivity, perEmissivity[e] == nil else { continue }
            guard let t = ThermalDecoder.temperatureTable(
                    meta: meta, shutterOffset: calibration.shutterOffset,
                    emissivity: e, range: measurementRange,
                    scale: calibration.scale, bias: calibration.bias) else { continue }
            perEmissivity[e] = lookup(smoothed, in: t)
        }
        frameLock.lock()
        let frameAreaMarkers = areaMarkers, frameLineMarkers = lineMarkers
        frameLock.unlock()
        let results: [(Measurement, MeasurementResult)] = items.compactMap { m in
            let source: [Double]
            if let e = m.emissivity {
                // A failed override must not silently fall back to a different
                // material's emissivity. Invalid measurements remain absent.
                guard let adjusted = perEmissivity[e] else { return nil }
                source = adjusted
            } else { source = temps }
            let result = MeasurementEngine.evaluate(m, temps: source, width: fw, height: fh,
                                                  markers: m.kind == .area ? frameAreaMarkers : frameLineMarkers)
            guard result.average.isFinite, result.minValue.isFinite, result.maxValue.isFinite
            else { return nil }
            return (m, result)
        }

        // Sticky objects. Seeding and following both happen here, on the
        // frame everyone else is looking at; the store itself is only ever
        // touched on the main queue, so the move lands on the next frame.
        var moves: [(name: String, dx: Int, dy: Int)] = []
        var untrackable: [String] = []
        for m in items where m.tracked {
            if !complete && !results.contains(where: { $0.0.id == m.id }) { continue }
            let c = m.centre
            if tracker.isTracking(m.name) {
                if let d = tracker.follow(m.name, centreX: c.x, centreY: c.y,
                                          temps: temps, width: fw, height: fh),
                   d.dx != 0 || d.dy != 0 {
                    moves.append((m.name, d.dx, d.dy))
                }
            } else if !tracker.start(m.name, centreX: c.x, centreY: c.y,
                                     halfWidth: c.halfW, halfHeight: c.halfH,
                                     temps: temps, width: fw, height: fh) {
                untrackable.append(m.name)
            }
        }
        let lostTracks = tracker.lost

        var compared: [String: Double] = [:]
        for (m, r) in results where !(m.tracked && lostTracks.contains(m.name)) {
            compared[m.name] = TemperatureComparison.value(m, r)
        }
        frameLock.lock()
        let comparisons = comparison.update(compared, at: ProcessInfo.processInfo.systemUptime)
        comparisonValues = compared
        lastComparisons = comparisons.readings
        frameLock.unlock()

        // Trend history. A spot contributes its own value, an area its
        // average; with nothing placed, the centre is plotted so the chart
        // still shows something useful.
        let now = CFAbsoluteTimeGetCurrent()
        var live = Set<String>()
        if showMax && complete { history.append(extremes.maxValue, for: "Max", at: now); live.insert("Max") }
        if showMin && complete { history.append(extremes.minValue, for: "Min", at: now); live.insert("Min") }
        if showCentre && centreValid { history.append(temps[centerIndex], for: "Centre", at: now); live.insert("Centre") }
        for (m, r) in results {
            history.append(r.average, for: m.name, at: now)
            live.insert(m.name)
        }
        history.retain(keys: live)

        // Snapshot for the CSV logger, which samples on its own timer.
        var row: [String: Double] = [:]
        if showMax && complete { row["Max"] = extremes.maxValue }
        if showMin && complete { row["Min"] = extremes.minValue }
        if showCentre && centreValid { row["Centre"] = temps[centerIndex] }
        for (m, r) in results {
            if m.kind == .spot {
                row[m.name] = r.average
            } else {
                row["\(m.name)_min"] = r.minValue
                row["\(m.name)_avg"] = r.average
                row["\(m.name)_max"] = r.maxValue
            }
        }

        for (name, reading) in comparisons.readings { row["\(name)_dT"] = reading.delta }

        var sparklines: [String: [Double]] = [:]
        if chartPosition == .inline {
            for (m, _) in results {
                sparklines[m.name] = history.recent(m.name, count: 48)
            }
        }

        let changes = detectChanges
            ? changeDetector.update(temps, width: fw, height: fh)
            : []
        let scaleMin = manualRange ? manualMin : extremes.minValue
        let scaleMax = manualRange ? manualMax : extremes.maxValue
        let detailEnhanced = complete && enhancesDetail
        var frameBuilding = activeBuilding
        var normalized: [UInt8]
        let toneCurve: ToneCurve?
        if complete {
            let domain: DisplayEnhancer.Domain = measurementRange == .high ? .highTemperatures : .temperatures
            let display = displayTemperatures ?? enhancer.process(temps, width: fw, height: fh, domain: domain)
            (normalized, toneCurve) = enhancer.normalize(display, from: scaleMin, to: scaleMax)
        } else {
            // A masked pixel must not enter spatial/temporal display filters.
            frameBuilding?.showsIsotherms = false
            enhancer.reset()
            normalized = ThermalProcessor.normalize(temps, from: scaleMin, to: scaleMax)
            toneCurve = nil
        }
        if frameBuilding?.reversesColours == true { normalized = normalized.map { 255 - $0 } }

        var note: String?
        if recorder.isRecordingVideo { note = "REC" }
        if recorder.isRunningInterval {
            note = (note.map { $0 + " · " } ?? "")
                + "TIMELAPSE \(recorder.intervalShotsTaken)"
        }
        if recorder.isLogging {
            note = (note.map { $0 + " · " } ?? "") + "LOG \(recorder.logRowsWritten)"
        }

        let rgb = rgbCamera.pair(at: capture.frameArrivalTime, rotation: turn)
        let nucDrift = calibration.referenceFPA.map { meta.fpaC - $0 }
        var frame = ThermalRenderer.Frame(
            temperatures: temps,
            normalized: normalized,
            imageWidth: fw,
            imageHeight: fh,
            extremes: extremes,
            centerTemp: temps[centerIndex],
            palette: palette,
            calibrationNote: calibrationNote(meta, missing: missing),
            scaleMin: scaleMin,
            scaleMax: scaleMax,
            measurements: results,
            histories: sparklines,
            isothermAbove: isothermAbove,
            isothermBelow: isothermBelow,
            recordingNote: note,
            showsMax: showMax && complete,
            showsMin: showMin && complete,
            showsCentre: showCentre && centreValid,
            changes: changes,
            lostTracks: lostTracks,
            rgbImage: rgb.image,
            rgbAlignment: rgb.alignment,
            fusionNote: rgb.note,
            detailEnhanced: detailEnhanced,
            toneCurve: toneCurve,
            building: frameBuilding,
            comparisons: comparisons.readings)
        if complete { upscaler.apply(to: &frame, rotation: turn) }

        let tBeforeRender = CFAbsoluteTimeGetCurrent()
        guard let image = ThermalRenderer.render(frame) else { return }
        let tRendered = CFAbsoluteTimeGetCurrent()

        frameLock.lock()
        if smoothed[centerIndex].isFinite { diagnostic.centreCount = smoothed[centerIndex] }
        if centreValid { diagnostic.centreC = temps[centerIndex] }
        snapshot = diagnostic
        if !empirical {
            referenceWindow.append(Calibration.Sample(raw: smoothed[centerIndex], meta: meta),
                                   temperature: temps[centerIndex], time: capture.frameArrivalTime)
            lastCalibrationTime = Date()
        }
        lastImage = image
        lastFrame = (frame, turn)
        lastTemps = temps
        lastResults = results
        lastLogRow = row
        frameLock.unlock()

        if publishToVirtualCam { virtualCam.publish(image) }
        let tPublished = CFAbsoluteTimeGetCurrent()
        recorder.appendVideoFrame(image)
        Profile.shared.record(compute: tBeforeRender - tStart,
                              render: tRendered - tBeforeRender,
                              publish: tPublished - tRendered,
                              total: CFAbsoluteTimeGetCurrent() - tStart)

        DispatchQueue.main.async { [weak self] in
            guard let self, self.isCurrentCapture(generation), self.rotation == turn else { return }
            for move in moves {
                self.measurements.move(name: move.name, dx: move.dx, dy: move.dy,
                                       width: fw, height: fh)
            }
            for name in untrackable {
                if let i = self.measurements.index(ofName: name) {
                    self.measurements.setTracked(false, at: i)
                }
            }
            if let name = untrackable.first {
                self.setCaptureStatus("\(name) has nothing to lock onto — that patch is too "
                                      + "even. Put the object over something with visible "
                                      + "contrast and track it again.")
                self.syncTrackButton()
            }
            if !comparisons.started.isEmpty {
                self.setCaptureStatus("ΔT alarm: " + comparisons.started.joined(separator: ", "))
                if self.comparisonSound { NSSound.beep() }
            }
            self.imageView.image = image
            if complete {
                self.setStatus(String(format: "min %.1fC   centre %.1fC   max %.1fC   %@",
                                      extremes.minValue, temps[centerIndex], extremes.maxValue,
                                      self.publishToVirtualCam
                                          ? "virtual camera: \(self.virtualCam.framesPublished) frames"
                                          : "virtual camera: off"))
            } else {
                let centre = centreValid ? String(format: "%.1f°C", temps[centerIndex]) : "—"
                self.setStatus("Empirical · centre \(centre) · hatched pixels unavailable · global min/max withheld")
            }
            if !self.chartView.isHidden {
                self.chartView.series = self.history.snapshot()
            }
            if Date().timeIntervalSince(self.lastTableReload) > 0.2 {
                self.lastTableReload = Date()
                self.updateBuildingResult()
                if let nucDrift { self.showNUC(NUCAdvice(drift: nucDrift, previous: self.nucAdvice)) }
                let selected = self.table.selectedRow
                self.table.reloadData()
                if selected >= 0 && selected < self.measurements.items.count {
                    self.table.selectRowIndexes([selected], byExtendingSelection: false)
                }
            }
        }
    }

    /// Colours every NUC button and explains why next to the one in the inspector.
    func showNUC(_ advice: NUCAdvice) {
        guard advice != nucAdvice || nucInfo.stringValue.isEmpty else { return }
        nucAdvice = advice
        for button in nucButtons + [toolbarNUC].compactMap({ $0 }) { advice.apply(to: button) }
        nucInfo.stringValue = advice.text
        nucInfo.textColor = advice.colour ?? .secondaryLabelColor
    }

    /// What the overlay says about how much the numbers can be trusted.
    private func calibrationNote(_ meta: ThermalDecoder.Metadata, missing: Int) -> String {
        if empirical, let profile {
            let span = String(format: "Empirical · %.1f…%.1f°C", profile.points[0].celsius, profile.points[2].celsius)
            if missing > 0 { return span + " · \(missing) masked · no global extrema" }
            return span + String(format: " · checks %+.1f / %+.1f°C · fixed material",
                                 profile.checkErrors[0], profile.checkErrors[1])
        }
        if let fpa = calibration.referenceFPA, abs(meta.fpaC - fpa) >= NUCAdvice.dueDrift {
            return String(format: "Sensor drift %+.1f°C • repeat NUC (⌘R)%@", meta.fpaC - fpa,
                          calibration.isCalibrated ? "" : " • uncalibrated")
        }
        if calibration.isCalibrated {
            return String(format: "calibrated (offset %.1f)", calibration.shutterOffset)
        }
        return "uncalibrated - press \u{2318}K on a known temperature"
    }

    private func lookup(_ values: [Double], in table: [Double]) -> [Double] {
        let maxIndex = Double(ThermalDecoder.tableSize - 1)
        return values.map { table[Int(max(0, min(maxIndex, $0.rounded())))] }
    }

    private func setStatus(_ text: String) {
        if Thread.isMainThread { statusLabel.stringValue = text }
        else { DispatchQueue.main.async { self.statusLabel.stringValue = text } }
    }

    private func setCaptureStatus(_ text: String) {
        if Thread.isMainThread { captureStatus.stringValue = text; syncToolbar() }
        else { DispatchQueue.main.async { self.captureStatus.stringValue = text; self.syncToolbar() } }
    }

    // Capture the image, mask, temperatures and orientation under the same lock.
    private func currentFrame() -> (image: CGImage, frame: ThermalRenderer.Frame, rotation: ImageRotation)? {
        frameLock.lock(); defer { frameLock.unlock() }
        guard let image = lastImage, let last = lastFrame else { return nil }
        return (image, last.frame, last.rotation)
    }

    // MARK: - Image actions

    @objc private func noop(_ sender: Any?) {}

    @objc private func linePointsChanged(_ sender: Any?) {
        applyLinePoints(tidy: true)
    }

    private func applyLinePoints(tidy: Bool) {
        let value = Int(linePointsField.stringValue.trimmingCharacters(in: .whitespaces)) ?? 3
        let count = max(1, min(MeasurementMarkers.limit, value))
        frameLock.lock()
        lineMarkers.crossingCount = lineModeControl.selectedSegment == 0 ? 0 : count
        lineMarkers.crossingMode = lineModeControl.selectedSegment == 2 ? .median : .average
        frameLock.unlock()
        if tidy { linePointsField.stringValue = String(count) }
    }

    @objc private func lineModeChanged(_ sender: NSSegmentedControl) {
        linePointsField.isEnabled = sender.selectedSegment != 0
        applyLinePoints(tidy: true)
    }

    @objc private func changeThresholdChanged(_ sender: Any?) {
        applyChangeThreshold(tidy: true)
    }

    private func applyChangeThreshold(tidy: Bool) {
        let v = Double(changeThresholdField.stringValue.replacingOccurrences(of: ",", with: "."))
        changeDetector.threshold = max(0.2, v ?? 2.0)
        guard tidy else { return }
        changeThresholdField.stringValue = String(format: "%.1f", changeDetector.threshold)
    }

    @objc private func rangeFieldChanged(_ sender: Any?) {
        applyRange(tidy: true)
    }

    private func applyRange(tidy: Bool) {
        manualMin = Double(minField.stringValue.replacingOccurrences(of: ",", with: ".")) ?? manualMin
        manualMax = Double(maxField.stringValue.replacingOccurrences(of: ",", with: ".")) ?? manualMax
        if manualMax <= manualMin { manualMax = manualMin + 1 }
        guard tidy else { return }
        minField.stringValue = String(format: "%.1f", manualMin)
        maxField.stringValue = String(format: "%.1f", manualMax)
    }

    @objc private func isothermChanged(_ sender: Any?) {
        isothermAbove = Double(isoAboveField.stringValue.replacingOccurrences(of: ",", with: "."))
        isothermBelow = Double(isoBelowField.stringValue.replacingOccurrences(of: ",", with: "."))
    }

    // MARK: - Menu actions

    @objc func selectPalette(_ sender: NSMenuItem) {
        defer { syncToolbar() }
        palette = Palette(rawValue: sender.tag) ?? .ironbow
    }

    @objc func selectChartPosition(_ sender: NSMenuItem) {
        defer { syncToolbar() }
        chartPosition = ChartPosition(rawValue: sender.tag) ?? .off
        view.needsLayout = true
    }

    @objc func selectRangeMode(_ sender: NSMenuItem) {
        defer { syncToolbar() }
        manualRange = sender.tag == 1
        updateRangeEnabled()
    }

    @objc func toggleMarker(_ sender: NSMenuItem) {
        defer { syncToolbar() }
        switch sender.tag {
        case 0: showMax.toggle()
        case 1: showMin.toggle()
        default: showCentre.toggle()
        }
    }

    @objc func rotateLeft(_ sender: Any?) { setRotation(rotation.turnedLeft()) }
    @objc func rotateRight(_ sender: Any?) { setRotation(rotation.turnedRight()) }
    @objc func resetRotation(_ sender: Any?) { setRotation(.none) }

    /// Turning the image turns the objects on it with it, so a marker stays on
    /// the thing it was measuring instead of jumping to a different part of
    /// the scene.
    private func setRotation(_ new: ImageRotation) {
        guard new != rotation else { return }
        rgbCamera.invalidateMotion()
        let old = frameSize
        let delta = ImageRotation(rawValue: (new.rawValue - rotation.rawValue + 4) % 4) ?? .none
        measurements.rotate(delta, width: old.width, height: old.height)
        rotation = new

        let size = frameSize
        imageView.sensorWidth = size.width
        imageView.sensorHeight = size.height
        // Both of these hold a picture of the scene in the old orientation.
        // The tracker re-seeds itself from the next frame; the change baseline
        // has to be taken again deliberately.
        tracker.stopAll()
        changeDetector.reset()
        enhancer.reset()
        table.reloadData()
        setStatus("IR rotation \(rotation.displayName) · RGB orientation unchanged. Check camera alignment.")
    }

    /// Sticky tracking for the selected object.
    ///
    /// The measurement keeps its size and its readouts; only where it sits
    /// changes. Templates are seeded by the capture pipeline, so this just
    /// sets the flag and lets the next frame do the work.
    @objc func toggleTrackSelected(_ sender: Any?) {
        let row = table.selectedRow
        guard measurements.items.indices.contains(row) else {
            setCaptureStatus("Select a measurement in the list first, then track it.")
            return
        }
        let m = measurements.items[row]
        measurements.setTracked(!m.tracked, at: row)
        if m.tracked { tracker.stop(m.name) }
        setCaptureStatus(m.tracked
            ? "\(m.name) is no longer following anything."
            : "\(m.name) is sticky: it follows what it is on until it loses it.")
        syncTrackButton()
        table.reloadData()
    }

    @objc func stopAllTracking(_ sender: Any?) {
        for i in measurements.items.indices { measurements.setTracked(false, at: i) }
        tracker.stopAll()
        syncTrackButton()
        table.reloadData()
        setCaptureStatus("Tracking off for every object.")
    }

    /// The button is the readout for the selected object's state, so it has to
    /// follow the selection as well as the toggle.
    func syncTrackButton() {
        let row = table.selectedRow
        let tracked = measurements.items.indices.contains(row)
            && measurements.items[row].tracked
        trackButton.title = tracked ? "Unstick object" : "Stick to object"
        trackButton.isEnabled = measurements.items.indices.contains(row)
        toolbarTrack?.title = tracked ? "Untrack" : "Track"
    }

    @objc func toggleVirtualCamera(_ sender: Any?) {
        defer { syncToolbar() }
        publishToVirtualCam.toggle()
        if !publishToVirtualCam { virtualCam.clear() }
    }

    @objc func toggleChangeDetection(_ sender: Any?) {
        defer { syncToolbar() }
        detectChanges.toggle()
        // Re-baseline on every switch-on, so the highlight always means
        // "changed since you asked".
        changeDetector.reset()
        setStatus(detectChanges
                  ? "Watching for new hot/cold spots relative to the scene as it is now."
                  : "New-spot detection off.")
    }

    @objc func toggleNoiseReduction(_ sender: Any?) {
        if measurementRange == .high {
            enhancer.reducesHighRangeNoise.toggle()
        } else {
            enhancer.reducesNoise.toggle()
        }
        syncWorkspace()
    }

    @objc func toggleDetail(_ sender: Any?) {
        enhancer.enhancesDetail.toggle()
        syncWorkspace()
    }

    @objc func toggleAutoContrast(_ sender: Any?) {
        enhancer.autoContrast.toggle()
        syncWorkspace()
    }

    /// From the sidebar list or the View menu.
    @objc func selectUpscaling(_ sender: Any?) {
        let index = (sender as? NSPopUpButton)?.indexOfSelectedItem ?? (sender as? NSMenuItem)?.tag ?? 0
        let network = SuperResolution.Network(rawValue: index) ?? .off
        if network != upscaling {
            upscaler.select(network)
            setCaptureStatus(network == .off ? "AI upscaling off." : "Loading \(network.displayName)…")
        }
        syncWorkspace()
    }

    // MARK: - Building workspace

    @objc private func buildingChanged(_ sender: Any?) { updateBuilding() }

    /// What the next frame will use; nil outside the Building workspace.
    var activeBuilding: BuildingAnalysis? {
        frameLock.lock(); defer { frameLock.unlock() }
        return buildingActive ? building : nil
    }

    /// Leaving the Building workspace switches all of it off, so it cannot
    /// colour the picture of something it does not apply to.
    private func updateBuilding() {
        func number(_ field: NSTextField, _ range: ClosedRange<Double>) -> Double? {
            Double(field.stringValue.replacingOccurrences(of: ",", with: ".")).flatMap { range.contains($0) ? $0 : nil }
        }
        var next = BuildingAnalysis()
        next.view = .init(rawValue: buildingView.indexOfSelectedItem) ?? .picture
        next.indoor = number(buildingIndoor, 0...50)
        next.outdoor = number(buildingOutdoor, -50...50)
        next.humidity = number(buildingHumidity, 1...100)
        next.minimumFactor = number(buildingLimit, 0.1...1) ?? 0.72
        next.showsIsotherms = buildingIsotherms.state == .on
        next.isothermStep = number(buildingStep, 0.2...50) ?? 1
        frameLock.lock()
        building = next
        buildingActive = workspace?.mode == .building
        frameLock.unlock()
        updateBuildingResult()
    }

    /// The selected measurement, or the whole picture when none is.
    private func updateBuildingResult() {
        frameLock.lock()
        let active = buildingActive, building = building, results = lastResults, temps = lastTemps
        frameLock.unlock()
        guard active else { return }
        var lines: [String] = []
        if let problem = building.problem { lines.append(problem) }
        else if building.view == .factor, let indoor = building.indoor, let outdoor = building.outdoor,
                indoor - outdoor < BuildingAnalysis.goodDifference {
            lines.append("Less than 10 °C between inside and outside: unreliable.")
        }
        let items = measurements.items, row = table.selectedRow
        if items.indices.contains(row) {
            if let result = results.first(where: { $0.0.name == items[row].name })?.1 {
                lines.append(building.summary(result.minValue, of: items[row].name))
            } else { lines.append("Selected measurement unavailable.") }
        } else if temps.allSatisfy({ $0.isFinite }), let coldest = temps.min() {
            lines.append(building.summary(coldest, of: "the picture"))
        } else if !temps.isEmpty {
            lines.append("Partial frame. Select a measurement within the calibrated span.")
        }
        let text = lines.joined(separator: "\n")
        guard buildingResult.stringValue != text else { return }
        buildingResult.stringValue = text
        workspace?.needsLayout = true
    }

    // MARK: - Temperature comparison

    /// Rebuilds the reference list from the objects that exist now.
    private func syncComparison() {
        frameLock.lock()
        let reference = comparison.reference, hasBaseline = comparison.hasBaseline
        frameLock.unlock()
        comparisonPicker.removeAllItems()
        comparisonPicker.addItem(withTitle: "Compare: off")
        comparisonPicker.addItems(withTitles: measurements.items.map(\.name))
        if hasBaseline { comparisonPicker.addItem(withTitle: "Saved baseline") }
        switch reference {
        case .off: comparisonPicker.selectItem(at: 0)
        case .object(let name): comparisonPicker.selectItem(withTitle: name)
        case .baseline: comparisonPicker.selectItem(withTitle: "Saved baseline")
        }
    }

    @objc private func comparisonChanged(_ sender: NSPopUpButton) {
        let index = sender.indexOfSelectedItem
        let items = measurements.items
        frameLock.lock()
        comparison.reference = index <= 0 ? .off
            : index <= items.count ? .object(items[index - 1].name) : .baseline
        lastComparisons = [:]
        frameLock.unlock()
        table.reloadData()
    }

    @objc private func comparisonLimitChanged(_ sender: Any?) {
        let value = Double(comparisonField.stringValue.replacingOccurrences(of: ",", with: ".")) ?? 5
        let limit = value.isFinite ? max(0.2, value) : 5
        frameLock.lock(); comparison.threshold = limit; frameLock.unlock()
        comparisonField.stringValue = String(format: "%.1f", limit)
    }

    @objc private func toggleComparisonSound(_ sender: NSButton) {
        comparisonSound = sender.state == .on
    }

    @objc private func saveComparisonBaseline(_ sender: Any?) {
        frameLock.lock()
        let values = comparisonValues
        if !values.isEmpty { comparison.saveBaseline(values) }
        frameLock.unlock()
        setCaptureStatus(values.isEmpty
            ? "Nothing to save: place a measurement and wait for a live reading."
            : "ΔT baseline saved for " + values.keys.sorted().joined(separator: ", ") + ".")
        syncComparison()
    }

    /// A NUC, range change or calibration shifts every reading, which would
    /// look like the scene having changed.
    private func invalidateBaseline() {
        frameLock.lock()
        let had = comparison.hasBaseline
        comparison.clearBaseline()
        frameLock.unlock()
        guard had else { return }
        setCaptureStatus("ΔT baseline cleared: the sensor or its calibration changed. Save it again.")
        syncComparison()
    }

    /// Call with frameLock held.
    private func clearComparisonReadings() {
        comparison.resetAlarms()
        comparisonValues = [:]
        lastComparisons = [:]
    }

    /// Checkmarks in the menus, so the menu is the readout for these settings
    /// now that they have no on-screen control.
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(selectEngine(_:)):
            item.state = item.tag == (empirical ? 1 : 0) ? .on : .off
            return canSwitchEngine
        case #selector(buildProfile(_:)):
            return isIRRunning && canSwitchEngine
        case #selector(verifyProfile(_:)):
            return empirical && isIRRunning && canSwitchEngine
        case #selector(selectPalette(_:)):
            item.state = item.tag == palette.rawValue ? .on : .off
        case #selector(selectChartPosition(_:)):
            item.state = item.tag == chartPosition.rawValue ? .on : .off
        case #selector(selectRangeMode(_:)):
            item.state = item.tag == (manualRange ? 1 : 0) ? .on : .off
        case #selector(toggleMarker(_:)):
            let on = [showMax, showMin, showCentre]
            item.state = on[min(item.tag, 2)] ? .on : .off
        case #selector(toggleVirtualCamera(_:)):
            item.state = publishToVirtualCam ? .on : .off
            return virtualCam.isAvailable
        case #selector(toggleChangeDetection(_:)):
            item.state = detectChanges ? .on : .off
        case #selector(toggleNoiseReduction(_:)):
            item.state = reducesNoise ? .on : .off
        case #selector(toggleDetail(_:)):
            item.state = enhancesDetail ? .on : .off
        case #selector(toggleAutoContrast(_:)):
            item.state = autoContrast ? .on : .off
        case #selector(selectUpscaling(_:)):
            item.state = item.tag == upscaling.rawValue ? .on : .off
        case #selector(selectDragTool(_:)):
            item.state = item.tag == dragTool.rawValue ? .on : .off
        case #selector(selectRange(_:)):
            item.state = item.tag == (measurementRange == .high ? 1 : 0) ? .on : .off
        case #selector(toggleTrackSelected(_:)):
            let row = table.selectedRow
            let tracked = measurements.items.indices.contains(row)
                && measurements.items[row].tracked
            item.title = tracked ? "Stop Tracking Selected Object" : "Track Selected Object"
            return measurements.items.indices.contains(row)
        case #selector(stopAllTracking(_:)):
            return measurements.items.contains { $0.tracked }
        case #selector(resetRotation(_:)):
            return rotation != .none
        case #selector(toggleVideo(_:)):
            item.title = recorder.isRecordingVideo ? "Stop Recording" : "Start Recording"
        case #selector(toggleInterval(_:)):
            item.title = recorder.isRunningInterval ? "Stop Time-lapse" : "Start Time-lapse"
        case #selector(toggleLog(_:)):
            item.title = recorder.isLogging ? "Stop CSV Log" : "Start CSV Log"
        default:
            break
        }
        return true
    }

    // MARK: - Measurement actions

    @objc private func removeMeasurement(_ sender: Any?) {
        let row = table.selectedRow
        guard measurements.items.indices.contains(row) else { return }
        let name = measurements.items[row].name
        tracker.stop(name)
        measurements.remove(at: row)
        frameLock.lock(); comparison.forget(name); frameLock.unlock()
        syncComparison()
        table.reloadData()
        syncTrackButton()
    }

    @objc private func clearMeasurements(_ sender: Any?) {
        measurements.removeAll()
        // Numbering starts again, so a saved "Ar1" would mean another object.
        frameLock.lock()
        comparison.clearBaseline()
        comparison.reference = .off
        clearComparisonReadings()
        frameLock.unlock()
        syncComparison()
        tracker.stopAll()
        history.clear()
        table.reloadData()
        syncTrackButton()
    }

    @objc private func applyEmissivity(_ sender: Any?) {
        let row = table.selectedRow
        guard row >= 0 else {
            setCaptureStatus("Select a measurement in the list first.")
            return
        }
        let text = emissivityField.stringValue.trimmingCharacters(in: .whitespaces)
        if text.isEmpty {
            measurements.setEmissivity(nil, at: row)
        } else if let v = Double(text.replacingOccurrences(of: ",", with: ".")),
                  v >= 0.01, v <= 1.0 {
            measurements.setEmissivity(v, at: row)
        } else {
            setCaptureStatus("Emissivity must be between 0.01 and 1.0.")
            return
        }
        let name = measurements.items[row].name
        frameLock.lock(); comparison.dropSaved(name); frameLock.unlock()
        syncComparison()
        table.reloadData()
    }

    // MARK: - Capture actions

    @objc private func toggleCSV(_ sender: NSButton) {
        recorder.savesCSV = (sender.state == .on)
    }

    @objc func savePhoto(_ sender: Any?) {
        guard let last = currentFrame() else {
            setCaptureStatus("No frame to save yet.")
            return
        }
        if upscaling.photoOnly, upscaler.isReady, last.frame.temperatures.allSatisfy({ $0.isFinite }) {
            setCaptureStatus("Upscaling the photo…")
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                guard let self else { return }
                var frame = last.frame
                frame.upscaled = self.upscaler.process(frame.normalized, rotation: last.rotation, photo: true)
                let redrawn = ThermalRenderer.render(frame) ?? last.image
                DispatchQueue.main.async {
                    self.writePhoto(redrawn, temps: frame.temperatures, width: frame.imageWidth, height: frame.imageHeight)
                }
            }
            return
        }
        writePhoto(last.image, temps: last.frame.temperatures,
                   width: last.frame.imageWidth, height: last.frame.imageHeight)
    }

    private func writePhoto(_ image: CGImage, temps: [Double], width: Int, height: Int) {
        do {
            let url = try recorder.savePhoto(image, temperatures: temps, width: width, height: height)
            setCaptureStatus("Saved \(url.lastPathComponent)"
                             + (recorder.savesCSV && !temps.isEmpty ? " (+ CSV)" : ""))
        } catch {
            setCaptureStatus(error.localizedDescription)
        }
    }

    @objc func toggleVideo(_ sender: Any?) {
        defer { syncToolbar() }
        if recorder.isRecordingVideo {
            recorder.stopVideo { [weak self] url in
                self?.recordButton.title = "Record Video"
                self?.setCaptureStatus(url.map { "Saved \($0.lastPathComponent)" }
                                       ?? "Recording stopped.")
            }
            return
        }
        guard isIRRunning, currentFrame() != nil else {
            setCaptureStatus("Start the IR camera and wait for a valid frame first.")
            return
        }
        do {
            try recorder.startVideo(width: ThermalRenderer.outputWidth,
                                    height: ThermalRenderer.outputHeight)
            recordButton.title = "Stop Recording"
            setCaptureStatus("Recording…")
        } catch {
            setCaptureStatus(error.localizedDescription)
        }
    }

    @objc func toggleInterval(_ sender: Any?) {
        defer { syncToolbar() }
        if recorder.isRunningInterval {
            recorder.stopInterval()
            intervalButton.title = "Start Time-lapse"
            setCaptureStatus("Time-lapse stopped after \(recorder.intervalShotsTaken) shots.")
            return
        }
        guard isIRRunning, currentFrame() != nil else {
            setCaptureStatus("Start the IR camera and wait for a valid frame first.")
            return
        }
        let seconds = Double(intervalSecondsField.stringValue) ?? 0
        let minutes = Double(intervalMinutesField.stringValue) ?? 0
        guard seconds > 0, minutes > 0 else {
            setCaptureStatus("Set an interval in seconds and a duration in minutes.")
            return
        }
        intervalButton.title = "Stop Time-lapse"
        let expected = Int((minutes * 60) / seconds)
        setCaptureStatus("Time-lapse: every \(Int(seconds))s for \(Int(minutes)) min "
                         + "(~\(expected) shots).")
        recorder.startInterval(every: seconds, forMinutes: minutes,
                               frame: { [weak self] in
            guard let last = self?.currentFrame() else { return nil }
            return (last.image, last.frame.temperatures, last.frame.imageWidth, last.frame.imageHeight)
        },
                               onShot: { [weak self] n in
            guard let self else { return }
            let left = Int(self.recorder.intervalRemaining)
            self.setCaptureStatus("Time-lapse: \(n) saved, \(left / 60)m \(left % 60)s left.")
        }, onFinish: { [weak self] in
            guard let self else { return }
            self.intervalButton.title = "Start Time-lapse"
            self.setCaptureStatus("Time-lapse finished: \(self.recorder.intervalShotsTaken) photos "
                                  + "in \(Recorder.outputDirectory.lastPathComponent).")
        })
    }

    @objc func toggleLog(_ sender: Any?) {
        defer { syncToolbar() }
        if recorder.isLogging {
            recorder.stopLog()
            logButton.title = "Start CSV Log"
            setCaptureStatus("Log stopped: \(recorder.logRowsWritten) rows in "
                             + (recorder.logURL?.lastPathComponent ?? "the output folder") + ".")
            return
        }
        let seconds = Double(logSecondsField.stringValue.replacingOccurrences(of: ",", with: ".")) ?? 0
        guard seconds > 0 else {
            setCaptureStatus("Set a logging interval in seconds.")
            return
        }
        frameLock.lock(); let columns = lastLogRow.keys.sorted(); frameLock.unlock()
        guard !columns.isEmpty else {
            setCaptureStatus("Nothing to log: enable a marker or place a measurement object.")
            return
        }
        do {
            try recorder.startLog(every: seconds, columns: columns, sample: { [weak self] in
                guard let self else { return [:] }
                self.frameLock.lock(); defer { self.frameLock.unlock() }
                return self.lastLogRow
            }, onTick: { [weak self] n in
                self?.setCaptureStatus("Logging \(columns.count) columns — \(n) rows.")
            })
            logButton.title = "Stop CSV Log"
        } catch {
            setCaptureStatus(error.localizedDescription)
        }
    }

    @objc func openOutputFolder(_ sender: Any?) {
        try? FileManager.default.createDirectory(at: Recorder.outputDirectory,
                                                 withIntermediateDirectories: true)
        NSWorkspace.shared.open(Recorder.outputDirectory)
    }

    // MARK: - Calibration

    @objc func saveRadiometry(_ sender: Any?) {
        frameLock.lock(); let frame = snapshot; frameLock.unlock()
        guard let frame else { setStatus("No sensor frame available yet."); return }
        do {
            let folder = Recorder.outputDirectory
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appendingPathComponent("radiometry-\(UUID().uuidString).json")
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            try encoder.encode(frame).write(to: url, options: .atomic)
            setStatus("Saved raw thermal data and camera metadata in " + url.lastPathComponent)
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch {
            setStatus("Snapshot failed: " + error.localizedDescription)
        }
    }

    private func clearReadings(resetReferenceWindow: Bool = true, keepImage: Bool = false) {
        frameLock.lock()
        if resetReferenceWindow { referenceWindow = Calibration.Window() }
        if !keepImage {
            lastImage = nil
            lastFrame = nil
        }
        lastTemps = []
        lastResults = []
        lastLogRow = [:]
        clearComparisonReadings()
        frameLock.unlock()
    }

    private func highRangePreview(_ raw: [UInt16], rotation turn: ImageRotation) -> ThermalRenderer.Frame? {
        let width = ThermalCapture.width, height = ThermalCapture.imageHeight
        let pixels = raw.prefix(width * height)
        guard pixels.count == width * height, let lo = pixels.min(), let hi = pixels.max(),
              lo < hi, hi < ThermalDecoder.tableSize else { return nil }
        let (w, h) = turn.size(width: width, height: height)
        let signal = turn.apply(ThermalProcessor.smooth(Array(pixels), width: width, height: height),
                                width: width, height: height)
        return renderHighPreview(signal, width: w, height: h, note: "HI PREVIEW · TEMPERATURE UNAVAILABLE")
    }

    private func renderHighPreview(_ signal: [Double], width: Int, height: Int, note: String) -> ThermalRenderer.Frame? {
        ThermalRenderer.Frame(
            temperatures: [], normalized: ThermalProcessor.normalizeHighPreview(signal),
            imageWidth: width, imageHeight: height, extremes: ThermalProcessor.extremes([]), centerTemp: .nan,
            palette: palette, calibrationNote: note,
            scaleMin: .nan, scaleMax: .nan, showsMax: false, showsMin: false,
            showsCentre: showCentre, isSignalPreview: true)
    }

    private func rejectTemperatureFrame(generation: UUID, preview raw: [UInt16]? = nil,
        reason: String = "Temperature unavailable: invalid sensor data or measurement parameters.") {
        let turn = rotation
        let preview = measurementRange == .high ? raw.flatMap { highRangePreview($0, rotation: turn) } : nil
        enhancer.reset()
        showTemperatureUnavailable(preview, generation: generation, rotation: turn, reason: reason)
    }

    private func showTemperatureUnavailable(_ preview: ThermalRenderer.Frame?, generation: UUID,
                                            rotation turn: ImageRotation, reason: String,
                                            resetReferenceWindow: Bool = true) {
        clearReadings(resetReferenceWindow: resetReferenceWindow, keepImage: preview != nil)
        var image: CGImage?
        if var frame = preview {
            let rgb = rgbCamera.pair(at: capture.frameArrivalTime, rotation: turn)
            frame.rgbImage = rgb.image
            frame.rgbAlignment = rgb.alignment
            frame.fusionNote = rgb.note
            upscaler.apply(to: &frame, rotation: turn)
            image = ThermalRenderer.render(frame)
            if let image {
                frameLock.lock()
                lastImage = image
                lastFrame = (frame, turn)
                frameLock.unlock()
                if publishToVirtualCam { virtualCam.publish(image) }
                recorder.appendVideoFrame(image)
            }
        }
        if image == nil {
            clearReadings(resetReferenceWindow: resetReferenceWindow)
            virtualCam.clear()
        }
        rgbCamera.clearIRSnapshot()
        changeDetector.reset()
        DispatchQueue.main.async { [weak self, image] in
            guard let self, self.isCurrentCapture(generation), self.rotation == turn else { return }
            self.imageView.image = image
            self.imageView.emptyMessage = reason
            self.updateBuildingResult()
            self.table.reloadData()
            self.setStatus(reason + (self.recorder.isLogging ? " · CSV paused" : ""))
        }
    }

    private func calibrationSample() -> Calibration.Sample? {
        guard !nucInProgress, calibration.reference != nil else {
            setStatus("Complete NUC (⌘R) before temperature calibration.")
            return nil
        }
        frameLock.lock()
        defer { frameLock.unlock() }
        guard Date().timeIntervalSince(lastCalibrationTime) < 2 else { return nil }
        guard let sample = referenceWindow.stable else {
            setStatus("Hold the centre on a steady target (five readings within 1°C) and retry.")
            return nil
        }
        return sample
    }

    @objc func calibrateTemperature(_ sender: Any?) {
        guard !empirical else { setStatus("Choose Standard to adjust standard calibration."); return }
        guard calibrationSample() != nil else { return }
        let alert = NSAlert()
        alert.messageText = "Calibrate against a known temperature"
        alert.informativeText = "Aim at a large, uniform, matte surface whose temperature you "
            + "have measured independently. Keep aiming there when you click Calibrate. "
            + "Do not assume a forehead is 36C or a metal pot is at the water temperature. "
            + "This adjusts the whole scene and keeps any existing two-point scale."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 80, height: 24))
        field.stringValue = String(format: "%.1f", referenceTemp)
        alert.accessoryView = field
        alert.addButton(withTitle: "Calibrate")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn,
              let known = Double(field.stringValue.replacingOccurrences(of: ",", with: ".")),
              known.isFinite,
              let sample = calibrationSample() else { return }

        let offset = Calibration.solveShutterOffset(
            startingAt: calibration.shutterOffset, knownTemp: known,
            centerRaw: sample.raw, meta: sample.meta,
            range: measurementRange,
            scale: calibration.scale, bias: calibration.bias)
        guard offset.isFinite,
              let model = sample.modelTemperature(shutterOffset: offset, range: measurementRange),
              abs(calibration.scale * model + calibration.bias - known) < 0.1 else {
            setStatus("Calibration did not converge. Check the reference temperature and try again.")
            return
        }
        capture.betweenFrames {
            calibration.shutterOffset = offset
            calibration.markCalibrated()
        }
        invalidateBaseline()
        referenceTemp = known
        setStatus(String(format: "Calibrated: centre = %.1fC (shutter offset %.2f)",
                         known, calibration.shutterOffset))
    }

    /// Solves the linear correction from two references at known
    /// temperatures.
    ///
    /// One point can only shift the readings. The high range comes out with
    /// the wrong *span* as well, and nothing you do to a single offset will
    /// stretch it, so two points are needed: they give scale and bias exactly.
    @objc func calibrateTwoPoint(_ sender: Any?) {
        guard !empirical else { setStatus("Choose Standard to adjust standard calibration."); return }
        guard calibrationSample() != nil else { return }

        func ask(_ which: String, _ hint: String) -> (sample: Calibration.Sample, temp: Double)? {
            let alert = NSAlert()
            alert.messageText = "Two-point calibration: \(which) reference"
            alert.informativeText = hint + "\n\nAim the centre crosshair at it, hold "
                + "steady, then type its independently measured surface temperature. "
                + "Keep aiming there when you click Use this. Avoid bare metal and "
                + "assumed forehead temperatures; both references need similar, high emissivity."
            let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 90, height: 24))
            alert.accessoryView = field
            alert.addButton(withTitle: "Use this")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn,
                  let t = Double(field.stringValue.replacingOccurrences(of: ",", with: ".")),
                  t.isFinite, let sample = calibrationSample()
            else { return nil }
            return (sample, t)
        }

        guard let cold = ask("cooler", "Something around room temperature works well.") else { return }
        guard let hot = ask("warmer", "The wider apart the two are, the better the fit.") else { return }

        guard hot.temp - cold.temp >= 5 else {
            setStatus("The warmer reference must be at least 5C above the cooler reference.")
            return
        }
        guard let fit = Calibration.twoPointFit(
            cold: cold.sample, coldTemp: cold.temp, hot: hot.sample, hotTemp: hot.temp,
            shutterOffset: calibration.shutterOffset, range: measurementRange) else {
            setStatus("Cannot fit these references: model readings must increase from cool "
                      + "to warm. Check the targets and let the camera settle, then try again.")
            return
        }
        capture.betweenFrames { calibration.setTwoPoint(scale: fit.scale, bias: fit.bias) }
        invalidateBaseline()
        setStatus(String(format: "Two-point calibration: scale %.4f, bias %.1f "
                         + "(from %.1fC and %.1fC).", fit.scale, fit.bias, cold.temp, hot.temp))
    }

    /// Closes the shutter, waits for the signal to actually go flat, averages
    /// a reference, then waits for the shutter to reopen.
    ///
    /// The waits are not decoration: shutter timing on this hardware is
    /// wildly variable (measured 0.15s to 7.6s just to reopen), and capturing
    /// the reference too early yields a reference full of real scene, which
    /// then gets subtracted out of every later frame.
    @objc func runNUC(_ sender: Any?) {
        guard !empirical || canSwitchEngine else { setStatus("Stop recording or logging before NUC."); return }
        guard let cameraControl, !nucInProgress else { return }
        capture.onFrame = nil
        discardProfile()
        frameLock.lock()
        captureGeneration = UUID()
        let generation = captureGeneration
        snapshot = nil
        frameLock.unlock()
        clearReadings()
        enhancer.reset()
        invalidateBaseline()
        table.reloadData()
        virtualCam.clear()
        imageView.image = nil
        imageView.emptyMessage = "Recalibrating sensor…"
        nucInProgress = true
        setStatus("Recalibrating sensor — keep a scene with thermal contrast in view.")
        showNUC(.running)
        let lock = NSLock()
        var sequence = ShutterSequence()
        capture.onFrame = { raw in
            lock.lock(); defer { lock.unlock() }
            sequence.observe(raw, at: ProcessInfo.processInfo.systemUptime)
        }

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            for _ in 0..<40 {
                // The generation check and USB command are atomic with OFF,
                // so a cancelled NUC cannot close the shutter on a new run.
                lock.lock(); let ready = sequence.ready; lock.unlock()
                if !ready { Thread.sleep(forTimeInterval: 0.25); continue }
                guard self.closeShutter(using: cameraControl, for: generation) else { break }
                lock.lock()
                sequence.didCloseCommand(at: ProcessInfo.processInfo.systemUptime)
                lock.unlock()
                Thread.sleep(forTimeInterval: 0.25)
                lock.lock(); let enough = sequence.full; lock.unlock()
                if enough { break }
            }

            lock.lock()
            sequence.release()
            let samples = sequence.samples
            lock.unlock()
            var reopened = false
            if samples.count >= 5 {
                for _ in 0..<100 {
                    guard self.isCurrentCapture(generation) else { return }
                    Thread.sleep(forTimeInterval: 0.1)
                    lock.lock(); reopened = sequence.reopened; lock.unlock()
                    if reopened { break }
                }
            }
            let frames = reopened ? samples : []
            DispatchQueue.main.async { [weak self] in
                guard let self, self.isCurrentCapture(generation) else { return }
                self.capture.onFrame = nil
                self.calibration.clearReference()
                let result = self.calibration.buildReference(
                    from: frames, measureColumnPattern: self.measurementRange == .high
                        && cameraControl.device == .t2s04b4)
                self.nucInProgress = false
                self.capture.onFrame = { [weak self] raw in
                    self?.handle(raw: raw, generation: generation)
                }

                let note: String
                if frames.isEmpty {
                    note = (samples.count < 5 ? "No stable shutter closure." : "Shutter reopening not confirmed.")
                        + " Aim at a scene with thermal contrast and retry NUC (⌘R)."
                    self.imageView.emptyMessage = note
                } else if result.applied {
                    note = "Sensor recalibrated (\(result.deadCount) dead pixels corrected)."
                } else if result.deadCount > 0 {
                    note = "Sensor recalibrated. \(result.deadCount) pixels looked defective — far more "
                        + "than normal, so that correction was skipped rather than smear the image."
                } else {
                    note = "Sensor recalibrated."
                }
                self.setStatus(note)
                self.showNUC(frames.isEmpty ? .missing : .fine(0))
            }
        }
    }

    func shutdown() {
        rgbCamera.stop()
        stopIRCamera()
    }
}

// MARK: - Measurement table

extension ThermalViewController: NSTableViewDataSource, NSTableViewDelegate {

    func numberOfRows(in tableView: NSTableView) -> Int {
        measurements.items.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?,
                   row: Int) -> NSView? {
        frameLock.lock()
        let results = lastResults
        let comparisons = lastComparisons
        frameLock.unlock()
        guard measurements.items.indices.contains(row) else { return nil }
        let m = measurements.items[row]
        let r = results.first { $0.0.id == m.id && $0.0.kind == m.kind }?.1

        let text: String
        switch tableColumn?.identifier.rawValue {
        // A tracked object is marked in the list too, so the state is visible
        // without hunting for the object on the image.
        case "name": text = m.tracked ? m.name + " \u{25CE}" : m.name
        case "min":  text = r.map { String(format: "%.1f", $0.minValue) } ?? "-"
        case "avg":  text = r.map { String(format: "%.1f", $0.average) } ?? "-"
        case "max":  text = r.map { String(format: "%.1f", $0.maxValue) } ?? "-"
        case "delta": text = comparisons[m.name].map { String(format: "%+.1f", $0.delta) } ?? "—"
        case "emis": text = m.emissivity.map { String(format: "%.2f", $0) } ?? "—"
        default:     text = ""
        }

        let field = NSTextField(labelWithString: text)
        field.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        if tableColumn?.identifier.rawValue == "delta", comparisons[m.name]?.alarm == true {
            field.textColor = .systemRed
        }
        field.alignment = tableColumn?.identifier.rawValue == "name" ? .left : .right
        return field
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let row = table.selectedRow
        syncTrackButton()
        guard measurements.items.indices.contains(row) else {
            emissivityField.stringValue = ""
            return
        }
        emissivityField.stringValue = measurements.items[row].emissivity
            .map { String(format: "%.2f", $0) } ?? ""
    }
}
