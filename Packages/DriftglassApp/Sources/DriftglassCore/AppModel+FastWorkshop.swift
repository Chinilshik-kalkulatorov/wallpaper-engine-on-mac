import Foundation
import LibraryKit

// 1.1.0 (docs/02-architecture.md, "Increment 12 contract": «a Workshop tab that shows a page at
// once»; research v110-workshop): what is asked ahead. After the thumbnails of the shown page have
// arrived, the next page of the same query and its thumbnails (at prefetch priority, one page
// ahead at most); the item page of a tile the pointer rests on for 400 ms (at most 20 per page
// view, one at a time). Only while the tab is on screen; a change of query, page or tab cancels
// what was asked ahead and has not started. Pages and pictures go through the catalogue, which
// keeps them on disk (`<support>/cache/workshop/v1`) and keeps the rules of the web requests.

extension AppModel {
    /// Item pages asked ahead for a resting pointer in one page view.
    nonisolated public static let workshopHoverLimit = 20

    func executeFastWorkshop(_ action: Action) async {
        switch action {
        case .workshopVisibility(let shown):
            guard workshopVisible != shown else { return }
            workshopVisible = shown
            if !shown { endWorkshopPrefetch() }
        case .workshopPrefetch:
            prefetchNextWorkshopPage()
        case .workshopHover(let id):
            hoverWorkshopTile(id)
        default:
            break
        }
    }

    /// The query of the page after the shown one, or nil when there is none to ask ahead.
    var nextWorkshopQuery: WorkshopQuery? {
        guard workshopVisible, workshop.opened, !workshop.loading, !workshop.showsSteamPages, workshop.relatedPaging == nil,
              let result = workshop.result, result.currentPage < min(result.totalPages, WorkshopQuery.maximumPage) else { return nil }
        var next = result.query
        next.page = result.currentPage + 1
        return next
    }

    func prefetchNextWorkshopPage() {
        guard let next = nextWorkshopQuery else { return }
        let key = next.normalized.address(base: "", language: "")
        guard workshopPrefetchedKey != key else { return }
        workshopPrefetchTask?.cancel()
        workshopPrefetchedKey = key
        let catalog = library.catalog
        workshopPrefetchTask = Task {
            _ = try? await catalog.prefetch(next, pictures: true)
        }
    }

    /// Cancels what was asked ahead and has not been sent (another query, page or tab).
    func endWorkshopPrefetch() {
        workshopPrefetchTask?.cancel()
        workshopPrefetchTask = nil
        workshopPrefetchedKey = nil
        workshopHoverTask?.cancel()
        workshopHoverTask = nil
    }

    func hoverWorkshopTile(_ id: String) {
        guard workshopVisible, let tile = workshop.tile(id), workshop.detailsID != id, workshopHoverTask == nil,
              workshopHoverCount < AppModel.workshopHoverLimit else { return }
        let catalog = library.catalog
        let item = tile.item
        workshopHoverCount += 1
        workshopHoverTask = Task { [weak self] in
            if await catalog.cachedDetails(id: id, tile: item).map({ !($0.staleness?.isStale ?? false) }) != true {
                _ = try? await catalog.details(id: id, tile: item, policy: .normal, priority: .prefetch)
            }
            self?.workshopHoverTask = nil
        }
    }

    /// The hover asked ahead now, for the tests.
    var workshopHoverInFlight: Task<Void, Never>? { workshopHoverTask }
}
