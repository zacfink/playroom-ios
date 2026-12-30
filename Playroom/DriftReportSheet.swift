import SwiftUI

struct DriftReportSheet: View {
    let sections: [ShelfSection]
    @Environment(\.dismiss) private var dismiss

    private var report: DriftReport {
        DriftAnalyzer.analyze(sections: sections)
    }

    var body: some View {
        let rep = report
        NavigationStack {
            List {
                Section("Per Project") {
                    ForEach(rep.projectScores, id: \.project) { row in
                        HStack {
                            Text(row.project)
                            Spacer()
                            Text("\(row.count)")
                                .font(.callout.monospacedDigit().weight(.semibold))
                                .foregroundStyle(row.count > 0 ? .orange : .secondary)
                        }
                        .frame(minHeight: 44)
                    }
                }

                ForEach(DriftFlag.Kind.allCases, id: \.self) { kind in
                    let items = rep.flags.filter { $0.kind == kind }
                    Section("\(kind.rawValue) · \(items.count)") {
                        if items.isEmpty {
                            Label("Nothing drifting here.", systemImage: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                        } else {
                            ForEach(items) { flag in
                                DisclosureGroup {
                                    ForEach(flag.values, id: \.self) { val in
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(val)
                                                .font(.caption.monospaced().weight(.semibold))
                                            Text((flag.locations[val] ?? []).joined(separator: ", "))
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                        .padding(.vertical, 2)
                                    }
                                } label: {
                                    HStack(spacing: 10) {
                                        if flag.kind == .colours {
                                            HStack(spacing: 3) {
                                                ForEach(flag.values.prefix(5), id: \.self) { hex in
                                                    Circle()
                                                        .fill(Color(hex: hex))
                                                        .frame(width: 16, height: 16)
                                                        .overlay(Circle().strokeBorder(.primary.opacity(0.2), lineWidth: 0.5))
                                                }
                                            }
                                        }
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(flag.values.map { "\($0) ×\(flag.counts[$0] ?? 0)" }.joined(separator: " · "))
                                                .font(.subheadline.weight(.medium))
                                            Text(flag.projects.joined(separator: ", "))
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    .frame(minHeight: 44)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Drift Report")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .frame(minWidth: 44, minHeight: 44)
                }
            }
        }
    }
}
