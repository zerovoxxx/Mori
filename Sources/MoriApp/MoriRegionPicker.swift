import SwiftUI
import MoriCore

struct MoriRegionPicker: View {
    @Environment(\.colorScheme) private var colorScheme
    @Binding var selection: String
    let savedRegion: String
    @State private var showingRegions = false
    @State private var query = ""
    @FocusState private var searchFocused: Bool

    private struct Region {
        let code: String
        let name: String?

        var label: String {
            guard let name else { return code }
            return "\(name)（\(code)）"
        }
    }

    private static let shortcuts = ["SG", "US", "JP"]
    private static let chinese = Locale(identifier: "zh_Hans")

    // Official alpha-2 codes from the public-domain IANA tzdb iso3166.tab.
    private static let isoCodes = """
        AD AE AF AG AI AL AM AO AQ AR AS AT AU AW AX AZ
        BA BB BD BE BF BG BH BI BJ BL BM BN BO BQ BR BS
        BT BV BW BY BZ CA CC CD CF CG CH CI CK CL CM CN
        CO CR CU CV CW CX CY CZ DE DJ DK DM DO DZ EC EE
        EG EH ER ES ET FI FJ FK FM FO FR GA GB GD GE GF
        GG GH GI GL GM GN GP GQ GR GS GT GU GW GY HK HM
        HN HR HT HU ID IE IL IM IN IO IQ IR IS IT JE JM
        JO JP KE KG KH KI KM KN KP KR KW KY KZ LA LB LC
        LI LK LR LS LT LU LV LY MA MC MD ME MF MG MH MK
        ML MM MN MO MP MQ MR MS MT MU MV MW MX MY MZ NA
        NC NE NF NG NI NL NO NP NR NU NZ OM PA PE PF PG
        PH PK PL PM PN PR PS PT PW PY QA RE RO RS RU RW
        SA SB SC SD SE SG SH SI SJ SK SL SM SN SO SR SS
        ST SV SX SY SZ TC TD TF TG TH TJ TK TL TM TN TO
        TR TT TV TW TZ UA UG UM US UY UZ VA VC VE VG VI
        VN VU WF WS YE YT ZA ZM ZW
        """

    private static let otherRegions = isoCodes.split(whereSeparator: \.isWhitespace)
        .map(String.init)
        .filter { !shortcuts.contains($0) && !RestrictedRegions.isRestricted(countryCode: $0) }
        .map { Region(code: $0, name: chinese.localizedString(forRegionCode: $0)) }

    private var matchingRegions: [Region] {
        var regions = Self.otherRegions
        // The saved code can predate this list. Keep it available while editing.
        if !Self.shortcuts.contains(savedRegion), !RestrictedRegions.isRestricted(countryCode: savedRegion),
           !regions.contains(where: { $0.code == savedRegion }) {
            regions.insert(Region(code: savedRegion, name: nil), at: 0)
        }
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return regions }
        let codeTerm = term.uppercased()
        return regions.filter {
            $0.code.contains(codeTerm) || $0.name?.localizedStandardContains(term) == true
        }
    }

    var body: some View {
        let isOtherRegion = !Self.shortcuts.contains(selection)
        let selectedRegion = Self.otherRegions.first { $0.code == selection }
        let menuTitle = isOtherRegion ? (selectedRegion?.label ?? selection) : "其他地区"

        HStack(spacing: 6) {
            ForEach(Self.shortcuts, id: \.self) { code in
                Button {
                    selection = code
                } label: {
                    Text(code).monospaced()
                }
                .buttonStyle(MoriButtonStyle(variant: selection == code ? .primary : .secondary, compact: true))
                .accessibilityAddTraits(selection == code ? .isSelected : [])
            }

            Button {
                query = ""
                showingRegions = true
            } label: {
                HStack(spacing: 6) {
                    Text(menuTitle)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .accessibilityHidden(true)
                }
            }
            .buttonStyle(MoriButtonStyle(variant: isOtherRegion ? .activeToggle : .secondary, compact: true))
            .accessibilityLabel("其他地区")
            .accessibilityValue(isOtherRegion ? menuTitle : "")
            .popover(isPresented: $showingRegions, arrowEdge: .bottom) {
                regionList(palette: MoriPalette.resolved(for: colorScheme))
            }
        }
    }

    private func regionList(palette: MoriPalette) -> some View {
        let matches = matchingRegions
        return VStack(alignment: .leading, spacing: 8) {
            TextField("搜索地区名称或代码", text: $query)
                .textFieldStyle(.roundedBorder)
                .focused($searchFocused)
                .defaultFocus($searchFocused, true)
                .onSubmit {
                    if matches.count == 1, let region = matches.first {
                        choose(region.code)
                    }
                }

            if matches.isEmpty {
                Text("没有匹配的地区")
                    .font(.system(size: 13))
                    .foregroundStyle(palette.ink3)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(matches, id: \.code) { region in
                            Button {
                                choose(region.code)
                            } label: {
                                HStack {
                                    Text(region.label)
                                    Spacer(minLength: 6)
                                    if region.code == selection {
                                        Image(systemName: "checkmark")
                                            .foregroundStyle(palette.brand)
                                            .accessibilityHidden(true)
                                    }
                                }
                                .font(.system(size: 13))
                                .foregroundStyle(palette.ink)
                                .padding(.horizontal, 8)
                                .frame(minHeight: 28)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(region.code == selection ? .isSelected : [])
                        }
                    }
                }
                .id(query)
            }
        }
        .padding(10)
        .frame(width: 292, height: 300)
    }

    private func choose(_ code: String) {
        selection = code
        showingRegions = false
    }
}
