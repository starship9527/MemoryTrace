import Foundation
import Observation

enum AppTab: Hashable {
    case record
    case timeline
    case checklist
    case settings
}

/// 跨页签导航：记录页 / 动态页点击清单卡片时，切到清单页并选中对应清单
@Observable
final class AppRouter {
    var selectedTab: AppTab = .record
    /// 待选中的清单 id，清单页读取后清空
    var focusChecklistId: UUID?
}
