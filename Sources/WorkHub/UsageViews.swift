import SwiftUI
import Charts
import WorkHubCore

enum NativeUsageSource: String, CaseIterable { case pi = "Pi", openRouter = "OpenRouter", codex = "Codex", claude = "Claude Code" }

struct NativeAIUsageView: View {
    @ObservedObject var model: NativeWorkflowModel
    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { timeline in
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    VStack(alignment: .leading, spacing: 6) { Text("Measured AI usage").font(.title2).fontWeight(.semibold); Text("Recorded tokens, provider allowances and credits have different meanings.").foregroundStyle(.secondary) }
                    Picker("Usage source", selection: $model.usageSource) { ForEach(NativeUsageSource.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).frame(maxWidth: 550)
                    switch model.usageSource {
                    case .pi: pi
                    case .openRouter: openRouter(now: timeline.date)
                    case .codex: AIUsageFeedsView(provider: "codex", feeds: model.usageFeeds)
                    case .claude: AIUsageFeedsView(provider: "claude", feeds: model.usageFeeds)
                    }
                    Divider()
                    Text("No subscription is inferred from an installed CLI. Missing or stale quotas stay unavailable. Pi metadata and OpenRouter API activity are never combined. No conversation, credential, browser or shell-history discovery is performed.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Button("Local model readiness…") { model.settingsSection = .models; model.page = .connections }
                }.padding(24).frame(maxWidth: 1100, alignment: .leading).frame(maxWidth: .infinity)
            }
        }
    }
    private var pi: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack { Label("Local Pi sessions", systemImage: "terminal").font(.headline); Spacer(); Button(model.usageScanBusy ? "Scanning…" : "Rescan local metadata", action: model.rescanUsage).disabled(model.usageScanBusy) }
            Text("30-day metadata window · "+(model.usageScannedAt?.formatted(date: .abbreviated, time: .shortened) ?? "not scanned this session")).font(.caption).foregroundStyle(.secondary)
            Text(UsagePresentation.piCoverage(model.piUsage)).font(.callout).foregroundStyle(.secondary)
            if UsagePresentation.hasMeasuredPiUsage(model.piUsage) {
                let usage = model.piUsage
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 155), alignment: .leading)], alignment: .leading, spacing: 16) {
                    metric("Reported tokens", WorkHubDisplayFormatting.count(usage.totalTokens))
                    metric("Responses", WorkHubDisplayFormatting.count(usage.assistantResponses))
                    metric("Reported cost", usage.reportedCostAvailable ? usage.costUSD.formatted(.currency(code: "USD")) : "Unavailable")
                }
                Text("Recorded tokens by model").font(.headline)
                Chart(Array(usage.models.prefix(12))) { item in
                    BarMark(x: .value("Recorded tokens", item.totalTokens), y: .value("Model", item.id))
                        .foregroundStyle(Color.accentColor.gradient)
                }.chartXAxis {
                    AxisMarks { value in
                        AxisGridLine(); AxisTick()
                        AxisValueLabel {
                            if let tokens = value.as(Double.self) { Text(tokens.formatted(.number.notation(.compactName))) }
                        }
                    }
                }.chartXAxisLabel("Provider-reported tokens · local 30-day sample")
                    .frame(height: max(180, CGFloat(min(12, usage.models.count))*38))
                    .accessibilityLabel("Recorded local Pi tokens by model, limited to the 12 largest models. Exact values follow.")
                if usage.models.count > 12 { Text("Chart shows the largest 12 models; all measured models are listed below.").font(.caption).foregroundStyle(.secondary) }
                DisclosureGroup("Exact model values · \(usage.models.count) models") {
                    ForEach(usage.models) { item in HStack(alignment: .firstTextBaseline) { Text(item.id).textSelection(.enabled); Spacer(); Text(WorkHubDisplayFormatting.count(item.totalTokens)+" tokens").monospacedDigit(); Text(item.reportedCostAvailable ? item.costUSD.formatted(.currency(code: "USD")) : "Cost unavailable").foregroundStyle(.secondary) }.padding(.vertical, 4) }
                }
                GroupBox("Reported token categories") {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Input \(WorkHubDisplayFormatting.count(usage.inputTokens)) · Output \(WorkHubDisplayFormatting.count(usage.outputTokens))")
                        Text("Cache read \(WorkHubDisplayFormatting.count(usage.cacheReadTokens)) · Cache write \(WorkHubDisplayFormatting.count(usage.cacheWriteTokens))")
                        Text("Totals use the source's reported total when available, with a category-sum fallback. Token accounting varies by provider; these are not account allowance or remaining tokens.").font(.caption).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(5)
                }
            } else { ContentUnavailableView("No measured Pi usage", systemImage: "chart.bar", description: Text("Use Pi locally, then rescan its supported usage metadata. No transcript text is included.")) }
        }
    }
    private func openRouter(now: Date) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack { Label("OpenRouter API account", systemImage: "point.3.connected.trianglepath.dotted").font(.headline); Spacer(); Button("Manage connection…") { model.openSettings(0) } }
            if !model.routerConnected {
                ContentUnavailableView("OpenRouter is not connected", systemImage: "link", description: Text("Connect an API key for its reported spend fields. Account credits and activity require an explicitly identified management key."))
            } else {
                HStack {
                    Button(model.routerRefreshing ? "Refreshing…" : "Refresh OpenRouter", action: model.refreshRouter).disabled(model.routerRefreshing || model.isRefreshing || model.offlineOnly)
                    Text(model.offlineOnly ? "Offline · provider reads paused" : (model.routerRefreshing ? "Loading provider data" : "Direct read-only provider requests")).font(.caption).foregroundStyle(.secondary)
                }
                if let error = model.routerError { Label(error, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.orange) }
                if let usage = model.routerUsage {
                    let stale = SourceFreshness.isStale(lastSuccess: usage.profile.lastRefreshed, now: now, staleAfter: 900) || model.offlineOnly || model.routerError != nil
                    Text("Checked "+usage.profile.lastRefreshed.formatted(date: .abbreviated, time: .shortened)+(stale ? " · cached/possibly stale; refresh before relying on balances" : " · reported snapshot")).font(.caption).foregroundStyle(stale ? .orange : .secondary)
                    GroupBox("This key · USD spend fields") {
                        VStack(alignment: .leading, spacing: 8) {
                            valueRow("Reported key usage", money(usage.keyUsage))
                            valueRow(stale ? "Last recorded key remaining" : "Reported key remaining", money(usage.keyRemaining))
                            valueRow("Reported key limit", money(usage.keyLimit))
                            if let reset = usage.keyReset { valueRow("Reported reset", reset) }
                            if let expiry = usage.keyExpiry { valueRow("Reported expiry", expiry) }
                            Text("No reported limit is different from zero credit or a known unlimited plan.").font(.caption).foregroundStyle(.secondary)
                        }.padding(5)
                    }
                    GroupBox("Account credits · management access") {
                        VStack(alignment: .leading, spacing: 8) {
                            if let credits = usage.accountCreditsRemaining { valueRow(stale ? "Last recorded credits" : "Reported credits", money(credits)) }
                            else { Text(usage.accountCreditsRequiresManagementKey ? "Unavailable · a management key is required. Existing key access remains connected." : (usage.accountCreditsError ?? "Account credits unavailable. Retry the provider read.")).foregroundStyle(.secondary) }
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(5)
                    }
                    if let activity = usage.activity {
                        GroupBox("Last 30 completed days · reported API activity") {
                            VStack(alignment: .leading, spacing: 14) {
                                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), alignment: .leading)], alignment: .leading) {
                                    metric("Requests", WorkHubDisplayFormatting.count(activity.requests))
                                    metric("Input + output tokens", WorkHubDisplayFormatting.count(activity.totalTokens))
                                    metric("Reported cost", activity.costUSD.formatted(.currency(code: "USD")))
                                }
                                Chart {
                                    BarMark(x: .value("Direction", "Input"), y: .value("Tokens", activity.inputTokens)).foregroundStyle(Color.accentColor)
                                    BarMark(x: .value("Direction", "Output"), y: .value("Tokens", activity.outputTokens)).foregroundStyle(Color.teal)
                                }.chartYAxisLabel("Tokens").frame(height: 200).accessibilityLabel("Reported OpenRouter activity tokens: input \(activity.inputTokens), output \(activity.outputTokens)")
                                Text("Input \(WorkHubDisplayFormatting.count(activity.inputTokens)) · Output \(WorkHubDisplayFormatting.count(activity.outputTokens))").font(.callout)
                                Text("Also reported: cached \(WorkHubDisplayFormatting.count(activity.cachedTokens)), reasoning \(WorkHubDisplayFormatting.count(activity.reasoningTokens)). These may overlap other categories and are not added again.").font(.caption).foregroundStyle(.secondary)
                                Text("Models: "+activity.models.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                            }.padding(5)
                        }
                    } else {
                        GroupBox("30-day account activity") { Text(usage.activityRequiresManagementKey ? "Unavailable · management key required. Pi totals remain separate." : (usage.activityError ?? "Activity is unavailable. Retry the provider read.")).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(5) }
                    }
                } else { ContentUnavailableView("Refresh to load provider data", systemImage: "arrow.clockwise", description: Text("A saved connection does not establish current balances or activity.")) }
            }
        }
    }
    private func money(_ value: Double?) -> String { value?.formatted(.currency(code: "USD")) ?? "Unavailable / not reported" }
    private func metric(_ title: String, _ value: String) -> some View { VStack(alignment: .leading, spacing: 5) { Text(title).font(.caption).foregroundStyle(.secondary); Text(value).font(.title3).fontWeight(.semibold).monospacedDigit() }.padding(.vertical, 4) }
    private func valueRow(_ title: String, _ value: String) -> some View { HStack(alignment: .firstTextBaseline) { Text(title).foregroundStyle(.secondary); Spacer(minLength: 16); Text(value).monospacedDigit().textSelection(.enabled) } }
}
