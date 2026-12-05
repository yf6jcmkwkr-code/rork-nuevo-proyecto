import Foundation

nonisolated enum EngineAvailability: String, Sendable {
    case available, notInstalled, notConfigured

    var label: String {
        switch self {
        case .available: "Disponible"
        case .notInstalled: "No instalado"
        case .notConfigured: "Sin configurar"
        }
    }
}

/// Declares what each AI/processing engine can do, its licence, cost and how it treats data.
nonisolated struct EngineInfo: Sendable, Identifiable {
    let id: String
    let name: String
    let version: String
    let kind: String
    let capabilities: [String]
    let license: String
    let cost: String
    let size: String
    let requirements: String
    let dataHandling: String
    let offline: Bool
    let isExternal: Bool
    let availability: EngineAvailability
}

nonisolated enum EngineRegistry {
    static let localID = "ios.native"

    static let engines: [EngineInfo] = [
        EngineInfo(
            id: localID, name: "iOS nativo · Vision + Core Image", version: ImagePipeline.engineVersion, kind: "Procesamiento nativo de iOS",
            capabilities: ["Detección de rostro y 76 puntos faciales", "Pose corporal", "Segmentación de persona", "Máscaras por zonas: piel, ojos, ojeras, cejas, labios, cabello, ropa y fondo", "Retoque local por zonas", "Ajustes de luz y color", "Nitidez y reducción de ruido", "Recorte y giro"],
            license: "Incluido en iOS, uso comercial permitido", cost: "Gratis", size: "0 MB (integrado)", requirements: "iOS 18 o posterior",
            dataHandling: "Todo ocurre en el iPhone. Nada sale del dispositivo.", offline: true, isExternal: false, availability: .available
        ),
        EngineInfo(
            id: "coreml.local", name: "Modelos Core ML locales", version: "-", kind: "Modelos locales",
            capabilities: ["Restauración facial", "Superresolución", "Segmentación de cabello y piel"],
            license: "Depende del modelo: se revisará antes de integrarlo", cost: "Gratis", size: "50–400 MB por modelo",
            requirements: "Descarga autorizada por ti; no se descarga nada automáticamente",
            dataHandling: "En el iPhone, sin conexión.", offline: true, isExternal: false, availability: .notInstalled
        ),
        EngineInfo(
            id: "external.generative", name: "Proveedor generativo externo", version: "-", kind: "Proveedor externo",
            capabilities: ["Reconstrucción con referencias", "Cabello, vestuario y cuerpo", "Extensión generativa", "Asistente con lenguaje natural"],
            license: "Según el proveedor", cost: "De pago por operación; se mostrará antes de ejecutar",
            size: "-", requirements: "Conexión a internet, tu autorización y un servidor seguro",
            dataHandling: "Enviaría la foto al proveedor solo con tu permiso explícito por operación.", offline: false, isExternal: true, availability: .notConfigured
        )
    ]

    static func engine(id: String) -> EngineInfo? { engines.first { $0.id == id } }
}

nonisolated enum FeatureState: String, Sendable {
    case implemented, pendingModel, pendingProvider, blocked

    var label: String {
        switch self {
        case .implemented: "Implementada, pendiente de probar en iPhone"
        case .pendingModel: "Pendiente de integrar un modelo"
        case .pendingProvider: "Pendiente de proveedor externo"
        case .blocked: "Bloqueada por limitación técnica"
        }
    }
}

nonisolated struct FeatureStatus: Sendable, Identifiable {
    let name: String
    let state: FeatureState
    var id: String { name }
}

/// Honest list of what each module does today.
nonisolated enum FeatureCatalog {
    static func features(for module: EditModule) -> [FeatureStatus] {
        switch module {
        case .rescue:
            [.init(name: "Reducción de ruido", state: .implemented),
             .init(name: "Recuperación de nitidez", state: .implemented),
             .init(name: "Mejora automática de luz y color", state: .implemented),
             .init(name: "Comparación con el original", state: .implemented),
             .init(name: "Original siempre protegido", state: .implemented),
             .init(name: "Recuperación de detalles faciales", state: .pendingModel),
             .init(name: "Reconstrucción facial con el Perfil Maestro", state: .pendingProvider),
             .init(name: "Corrección de daños", state: .pendingModel),
             .init(name: "Dos tandas de 12 alternativas", state: .pendingProvider)]
        case .skin:
            [.init(name: "Iluminación facial por zona", state: .implemented),
             .init(name: "Suavizado que conserva textura", state: .implemented),
             .init(name: "Ojeras", state: .implemented),
             .init(name: "Retoque natural por intensidad", state: .implemented),
             .init(name: "Eliminar granos y manchas concretas", state: .pendingModel)]
        case .face:
            [.init(name: "Ojos, cejas y labios por zona", state: .implemented),
             .init(name: "Luz del rostro", state: .implemented),
             .init(name: "Recuperación facial", state: .pendingModel),
             .init(name: "Sonrisa y expresiones", state: .pendingProvider),
             .init(name: "Adaptación a perspectiva", state: .pendingProvider)]
        case .hair:
            [.init(name: "Color, matices y reflejos", state: .implemented),
             .init(name: "Protección de rostro y fondo", state: .implemented),
             .init(name: "Peinados, volumen y textura", state: .pendingProvider)]
        case .body:
            [.init(name: "Ajustes de proporciones y silueta", state: .pendingProvider),
             .init(name: "Correcciones anatómicas", state: .pendingProvider),
             .init(name: "Preservar ropa y entorno", state: .pendingModel)]
        case .wardrobe:
            [.init(name: "Color de la ropa por zona", state: .implemented),
             .init(name: "Fondo: desenfoque, brillo y color", state: .implemented),
             .init(name: "Cambio y sustitución de prendas", state: .pendingProvider),
             .init(name: "Alternativas de vestuario", state: .pendingProvider)]
        case .pro:
            [.init(name: "Luz y exposición", state: .implemented),
             .init(name: "Contraste, luces y sombras", state: .implemented),
             .init(name: "Color, saturación y temperatura", state: .implemented),
             .init(name: "Nitidez", state: .implemented),
             .init(name: "Acabado editorial", state: .implemented),
             .init(name: "Deshacer y rehacer", state: .implemented)]
        case .framing:
            [.init(name: "Recortes por proporción", state: .implemented),
             .init(name: "Giro", state: .implemented),
             .init(name: "Ampliación con superresolución", state: .pendingModel),
             .init(name: "Extensión generativa", state: .pendingProvider),
             .init(name: "Clonado y eliminación de elementos", state: .pendingModel)]
        case .assistant:
            [.init(name: "Instrucciones de luz, color y nitidez en español", state: .implemented),
             .init(name: "Confirmación antes de ejecutar", state: .implemented),
             .init(name: "Ediciones por zonas (ojos, cabello, piel, ropa, fondo)", state: .implemented),
             .init(name: "Comprensión con IA generativa", state: .pendingProvider)]
        }
    }

    static func hasLocalTools(_ module: EditModule) -> Bool {
        [.rescue, .pro, .framing, .skin, .face, .hair, .wardrobe].contains(module)
    }

    static func usesZones(_ module: EditModule) -> Bool {
        [.skin, .face, .hair, .wardrobe].contains(module)
    }
}
