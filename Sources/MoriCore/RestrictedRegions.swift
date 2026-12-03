import Darwin
import Foundation

/// 10-country restriction list and offline APNIC mainland China IPv4 range lookup.
public enum RestrictedRegions {
    public static let countries: [String: String] = [
        "CN": "中国大陆",
        "HK": "香港",
        "MO": "澳门",
        "RU": "俄罗斯",
        "KP": "朝鲜",
        "IR": "伊朗",
        "SY": "叙利亚",
        "CU": "古巴",
        "BY": "白俄罗斯",
        "VE": "委内瑞拉",
    ]

    public static let orderedCodes: [String] = ["CN", "HK", "MO", "RU", "KP", "IR", "SY", "CU", "BY", "VE"]

    public static func name(forCountryCode code: String?) -> String? {
        guard let code = code?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
              !code.isEmpty else { return nil }
        return countries[code]
    }

    public static func isRestricted(countryCode: String?) -> Bool {
        name(forCountryCode: countryCode) != nil
    }

    public static func isRestricted(ip: String?, countryCode: String? = nil) -> Bool {
        if isRestricted(countryCode: countryCode) { return true }
        guard let ip else { return false }
        if OfflineCNIPv4.contains(ip) { return true }
        return isKnownChineseIPv6DNS(ip)
    }

    public static func restrictionReason(ip: String?, countryCode: String? = nil) -> String? {
        if let code = countryCode?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
           let label = countries[code] {
            return "出口地区为受限地区 \(label)（\(code)）。"
        }
        if let ip, OfflineCNIPv4.contains(ip) {
            return "出口 IP 命中离线中国大陆 IPv4 网段（受限地区硬阻断）。"
        }
        if let ip, isKnownChineseIPv6DNS(ip) {
            return "出口 IP 命中中国大陆 IPv6 网段（受限地区硬阻断）。"
        }
        return nil
    }

    /// Known Chinese public/ISP IPv6 DNS and allocation prefixes.
    public static func isKnownChineseIPv6DNS(_ rawIP: String) -> Bool {
        guard let normalized = IPAddress.normalized(rawIP), normalized.contains(":") else { return false }
        var v6 = in6_addr()
        guard inet_pton(AF_INET6, normalized, &v6) == 1 else { return false }
        let bytes = withUnsafeBytes(of: &v6) { Array($0) }
        guard bytes.count == 16 else { return false }
        // IPv4-mapped IPv6 ::ffff:a.b.c.d
        if bytes[0..<10].allSatisfy({ $0 == 0 }) && bytes[10] == 0xff && bytes[11] == 0xff {
            let ipv4 = (UInt32(bytes[12]) << 24) | (UInt32(bytes[13]) << 16) | (UInt32(bytes[14]) << 8) | UInt32(bytes[15])
            return OfflineCNIPv4.contains(ipv4: ipv4)
        }
        let word0 = (UInt32(bytes[0]) << 24) | (UInt32(bytes[1]) << 16) | (UInt32(bytes[2]) << 8) | UInt32(bytes[3])
        if word0 == 0x2400_3200 || word0 == 0x2400_da00 || word0 == 0x2402_4e00 || word0 == 0x2001_0da8 {
            return true
        }
        if (word0 >> 4) == 0x240c_000 { return true }
        if (word0 >> 12) == 0x240e_0 || (word0 >> 12) == 0x2408_8 || (word0 >> 12) == 0x2409_8 {
            return true
        }
        return false
    }

    public static func isChineseDNSResolver(_ ip: String) -> Bool {
        OfflineCNIPv4.contains(ip) || isKnownChineseIPv6DNS(ip)
    }
}

/// Offline binary-search lookup over merged contiguous APNIC mainland China IPv4 ranges.
/// Derived from public APNIC delegated data (6,204 raw CIDRs merged into 4350 disjoint ranges).
public enum OfflineCNIPv4 {
    public static var rangeCount: Int { ranges.count }

    public static func parseIPv4(_ rawIP: String) -> UInt32? {
        let trimmed = rawIP.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("\0"), !trimmed.contains(":") else { return nil }
        var addr = in_addr()
        guard inet_pton(AF_INET, trimmed, &addr) == 1 else { return nil }
        return UInt32(bigEndian: addr.s_addr)
    }

    public static func contains(_ rawIP: String) -> Bool {
        if let v4 = parseIPv4(rawIP) {
            return contains(ipv4: v4)
        }
        guard let normalized = IPAddress.normalized(rawIP), normalized.contains(":") else { return false }
        var v6 = in6_addr()
        guard inet_pton(AF_INET6, normalized, &v6) == 1 else { return false }
        let bytes = withUnsafeBytes(of: &v6) { Array($0) }
        guard bytes.count == 16,
              bytes[0..<10].allSatisfy({ $0 == 0 }),
              bytes[10] == 0xff, bytes[11] == 0xff else { return false }
        let v4 = (UInt32(bytes[12]) << 24) | (UInt32(bytes[13]) << 16) | (UInt32(bytes[14]) << 8) | UInt32(bytes[15])
        return contains(ipv4: v4)
    }

    public static func contains(ipv4: UInt32) -> Bool {
        var low = 0
        var high = ranges.count - 1
        while low <= high {
            let mid = low + (high - low) / 2
            let pair = ranges[mid]
            if ipv4 < pair.lowerBound {
                if mid == 0 { return false }
                high = mid - 1
            } else if ipv4 > pair.upperBound {
                low = mid + 1
            } else {
                return true
            }
        }
        return false
    }

    private static let ranges: [ClosedRange<UInt32>] = {
        guard let data = Data(base64Encoded: encodedRanges, options: .ignoreUnknownCharacters) else {
            return []
        }
        let count = data.count / 8
        var output: [ClosedRange<UInt32>] = []
        output.reserveCapacity(count)
        data.withUnsafeBytes { raw in
            for idx in 0..<count {
                let start = UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: idx * 8, as: UInt32.self))
                let end = UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: idx * 8 + 4, as: UInt32.self))
                if start <= end {
                    output.append(start...end)
                }
            }
        }
        return output
    }()

    private static let encodedRanges = """
        AAEAAf8DAAEACAAB/w8AAQAgAAH/PwABAAABAf8AAQEAAgEB/z8BAQAAAgH/AgIBAAQCAf9/AgEAAAMB//8DAQABBAH/fwQB
        AAAIAf//CAEAAAoB/wkKAQALCgH/fwoBAAAMAf//DwEAABgB//8fAQAALQH//y0BAAAwAf//MwEAADgB//8/AQAARAH//0cB
        AABQAf//XwEAAHQB/wF2AQAEdgH/H3YBACV2Af8vdgEAOHYB/z92AQBgdgH//3cBAAC0Af//uQEAALwB///HAQAAygH//88B
        AIoKBf+MCgUAjwoF/48KBQAEgAj/B4AIACCACP9vgAgAAIEI/x+UCAAklAj/J5QIACmUCP8plAgAK5QI/yuUCABAlAj/J5YI
        AECWCP9BlggAAJgI/3+iCAAAowj//6sIAACwCP+fsAgAAAAO/wcADgAMAA7/DwAOAAABDv8DAQ4AGAEO/xsBDgBsAQ7/bwEO
        AAAQDv//Hw4AgGYO/4NmDgC0Zg7/t2YOAABnDv//fw4AAIIO//+DDgAAhg7//4cOAACQDv//nw4APMAO/z/ADgBMwA7/T8AO
        AADEDv//xQ4AAMwO///NDgAA0A7//98OAI4CEP+PAhAAgAAb/4cAGwCgABv/pwAbALwAG/+/ABsAzAAb/9cAGwAACBv//x8b
        AOgiG//vIhsAACQb//8vGwAoMhv/LzIbAIAyG///MhsASDYb/082GwCYNhv/nzYbAMA2G///NhsAymIb/8tiGwDQYhv//2Ib
        AIBjG///YxsAAGcb//9nGwCAahv/v2obAMxqG//PahsAIG0b/z9tGwB8bRv/f20bAABwG/8/cBsAUHAb/19wGwBwcBv/d3Ab
        AIBxG/+/cRsAAHMb/39zGwAsdBv/L3QbAEh5G/9PeRsAeHkb/395GwAAgBv//4EbANyDG//fgxsAAJAb//+QGwAAlBv//58b
        AAC4G///4xsAAAAk/wMAJAAIACT//wEkAAAEJP//ByQAABAk/x8lJAAkJST/JSUkACclJP8/JSQAACgk//8xJADiMiT/4zIk
        AP4yJP//MyQAADgk//8/JAAAYCT//98kAAD4JP//+yQAAP4k///+JAB0/yT/d/8kAID/JP+D/yQApP8k/6f/JACs/yT/s/8k
        AAAAJ/8AACcAAgAn//8AJwAAQCf/y2EnANBhJ///bCcAAIAn//+/JwAASCj//0koAIB9KP//fSgAQH4o/39+KAAAoij//6Io
        AAAAKv8DACoACAAq/xsAKgAgACr/PwAqAIAAKv/HACoAyQAq/zsBKgCAASr//wEqAAAEKv//ByoAADAq//87KgAAPir/rz4q
        ALQ+Kv+/PioAAD8q//8/KgAAUCr//1EqAEBTKv9TUyoAWFMq//9fKgBAYCr/Z2AqAGxgKv//YSoAAGMq/3NjKgB4Yyr/f2Mq
        AABkKv//ZyoAAHgq/x97KgAkeyr//3sqAACAKv//jyoAAJwq/x+cKgAknCr/e7sqAIC7Kv//uyoAAMAq///HKgAAySr/f8kq
        AADKKv/58CoAAPIq////KgAAiCv//5ErAACUK///lysAALAr///FKwAM4Cv/D+ArABjgK/8b4CsALOAr/y/gKwA04Cv/O+Ar
        AETgK/9L4CsAUOAr/1PgKwBk4Cv/Z+ArAKDgK/+j4CsAsOAr/7PgKwC44Cv/u+ArAMjgK//b4CsA8OAr//PgKwBM4Sv/T+Er
        AFThK/9X4SsAeOEr/3vhKwCv4Sv/r+ErALThK/+34SsA0OEr/9PhKwDY4Sv/9+ErAPzhK///4SsAIOIr/3viKwCA4iv/1+Ir
        AOziK/8L4ysAIOMr/2vjKwCI4yv/k+MrAJjjK/+34ysAvOMr/9/jKwDo4yv/6+MrAPjjK/9H5CsATOQr/0/kKwBk5Cv/Z+Qr
        AHTkK/975CsAhOQr/4vkKwCU5Cv/m+QrALzkK/+/5CsAzOQr/8/kKwDw5Cv/8+QrACjlK/8r5SsAMOUr/zPlKwA45Sv/O+Ur
        AGDlK/9j5SsAiOUr/5PlKwCo5Sv/x+UrANjlK//f5SsA6OUr/+/lKwAU5iv/F+YrACDmK/8j5isAROYr/0vmKwB85iv/f+Yr
        ANzmK///5isAIOcr/y/nKwBQ5yv/b+crAIjnK/+35ysAAOwr/8PtKwDI7Sv/M+8rAHTvK/977ysArO8r/7HvKwCz7yv/s+8r
        AADwK/8D8CsAOPAr/z/wKwBE8Cv/T/ArAFTwK/9X8CsAfPAr/4vwKwCc8Cv/n/ArAMDwK//f8CsA8PAr/xfxKwAw8Sv/M/Er
        AEzxK/9f8SsAZPEr/2XxKwBw8Sv/c/ErAKjxK/+78SsA0PEr//PxKwD48Sv/+/ErAAjyK/8f8isAMPIr/zPyKwA18iv/NvIr
        ADjyK/9D8isASPIr/2PyKwCQ8iv/q/IrALTyK/+38isAvfIr/8fyKwDM8iv/z/IrANjyK//f8isA/PIr///yKwAE8yv/E/Mr
        AFjzK/9b8ysAgPMr/4PzKwCI8yv/i/MrAJDzK/+X8ysAnPMr/5/zKwC08yv/t/MrAOTzK//r8ysA9PMr//fzKwAA9iv/Y/Yr
        AHD2K/9z9isA5PYr/+f2KwAE9yv/C/crACz3K/8z9ysARPcr/0f3KwBM9yv/T/crAFT3K/9n9ysAbPcr/3P3KwCU9yv/m/cr
        ALD3K/+/9ysAxPcr/+P3KwDo9yv/B/grABT4K/8X+CsAHPgr/x/4KwAw+Cv/M/grAEz4K/+X+CsAsPgr/9P4KwDk+Cv/6/gr
        APT4K//3+CsABPkr/wf5KwB4+Sv/e/krAIT5K/+L+SsAkPkr/6v5KwDA+Sv/w/krAOz5K//v+SsABPor/wf6KwAM+iv/F/or
        ABz6K/8n+isAYPor/2f6KwBs+iv/c/orAID6K/+D+isAkPor/5f6KwCg+iv/o/orAKj6K/+r+isAsPor/7X6KwDI+iv/y/or
        ANT6K//f+isA7Por/+/6KwD0+iv/9/orAAT7K/8H+ysAJPsr/yf7KwB2+yv/d/srAMD7K//D+ysA6Psr/+v7KwD0+yv/9/sr
        ADD8K/8z/CsAOPwr/zv8KwAA/iv/C/4rABj+K/8b/isAJP4r/yf+KwAs/iv/L/4rADT+K/83/isASP4r/0v+KwBU/iv/X/4r
        AGT+K/9r/isAcP4r/3f+KwCA/iv/g/4rAIj+K/+f/isAqP4r/6/+KwC0/iv/y/4rAND+K//T/isA3P4r//P+KwD4/iv/C/8r
        ADD/K/8z/ysAQP8r/0//KwBU/yv/V/8rAGD/K/9j/ysAkP8r/5P/KwCw/yv/s/8rALj/K/+7/ysAwP8r/8P/KwDI/yv/1/8r
        AOD/K//r/ysA9P8r//f/KwB4Hiz/eB4sAMAoLf//KC0AEEEt/x9BLQCEcC3/h3AtALxwLf+/cC0A0HAt/99wLQDkcC3/73At
        AAxxLf8fcS0AKHEt/ytxLQA0cS3/O3EtAEhxLf9LcS0AkHEt/5dxLQCocS3/q3EtALBxLf+zcS0AuHEt/7txLQDIcS3/ynEt
        AMxxLf/fcS0A8HEt//NxLQD8cS3/A3ItACByLf8jci0AKHIt/ytyLQA0ci3/N3ItAGByLf9jci0AiHIt/4tyLQDEci3/y3It
        AORyLf/nci0A/HIt//9yLQAScy3/E3MtACxzLf8vcy0AZHMt/2dzLQB4cy3/e3MtAIRzLf+Hcy0AkHMt/5NzLQCccy3/n3Mt
        AKRzLf+ncy0AyHMt/8tzLQDUcy3/13MtAPRzLf/7cy0AEHQt/xN0LQAYdC3/G3QtACB0Lf8ndC0ANHQt/zd0LQBgdC3/Z3Qt
        AIx0Lf+PdC0AmHQt/5t0LQDQdC3/03QtAAh1Lf8LdS0AFHUt/xd1LQBEdS3/R3UtAHx1Lf9/dS0A/HUt//91LQAqdy3/K3ct
        ADx3Lf9Ldy0AaHct/2t3LQB0dy3/d3ctAOh3Lf/rdy0AZHgt/2d4LQCMeC3/j3gtAKR4Lf+neC0A8Hgt//N4LQA0eS3/N3kt
        AEB5Lf9LeS0AXHkt/195LQCseS3/s3ktANd5Lf/XeS0A8Hkt/yt6LQA8ei3/d3otAKB6Lf/bei0AHHst/yd7LQAsey3/W3st
        AHh7Lf97ey0AgHst/4t7LQCUey3/n3stAKR7Lf+7ey0AzHst/897LQDUey3/13stAOB7Lf8DfC0AFHwt/xd8LQAcfC3/J3wt
        AER8Lf9HfC0ATHwt/1N8LQBkfC3/Z3wtAHx8Lf9/fC0ArHwt/7N8LQDQfC3/03wtAPh8Lf/7fC0AGH0t/xt9LQAsfS3/L30t
        ADR9Lf87fS0ATH0t/2d9LQCIfS3/i30tADB+Lf83fi0AZH4t/2d+LQBsfi3/e34tANR+Lf/Xfi0A3H4t/99+LQAIfy3/D38t
        AIB/Lf+Dfy0AkH8t/5d/LQCcfy3/n38tAAj4Lf8L+C0AUPgt/1f4LQBg+C3/b/gtAID4Lf+H+C0AzPgt/wf5LQAM+S3/J/kt
        AHD5Lf9z+S0AvPkt/9f5LQAM+i3/E/otABz6Lf8r+i0ATPot/2P6LQBo+i3/m/otAKT6Lf+n+i0AtPot/8P6LQAA+y3/A/st
        AAj7Lf8L+y0AEPst/xf7LQA0+y3/N/stAFT7Lf9n+y0AePst/3/7LQCM+y3/4/stAPj7Lf/5+y0AAPwt/wf8LQAJ/C3/M/wt
        AFj8Lf9j/C0AaPwt/4/8LQCU/C3/s/wtAMD8Lf/r/C0AAP0t/1f9LQBc/S3/e/0tAIT9Lf/z/S0AAP4t/xf+LQAc/i3/H/4t
        ACj+Lf8r/i0AMP4t/+f+LQDs/i3/8/4tAPj+Lf/7/i0AAP8t/3v/LQCI/y3/+/8tAABcL///fy8AAAQx/4MEMQCgBDH/rwQx
        ALIEMf//BzEAADMx/x8zMQA2MzH/PzMxAFgzMf9/MzEA4jMx/+MzMQAANDH//zcxAABAMf//XzEAAHAx//97MQAAgDH/AIAx
        AAKAMf8HgDEAAIwx//+NMQAAmDH//5sxAADQMf//0zEAPNUx/z3VMQAA3DH//98xAADoMf//6zEAAO8x/z/vMQDA7zH//+8x
        AOD2Mf/h9jEA5PYx/+n2MQDs9jH///YxAABQNP//UzQAAII0//+DNAAA3jb//982AACwOf//sTkAAA46/wcOOgAQDjr//xk6
        AAAeOv//PzoA6EE6/+9BOgAAQjr//0M6AOBEOv//RDoAAFI6/39SOgAAUzr//1M6AEBXOv9/VzoAgGM6//9lOgAAdDr//3c6
        AACAOv//hzoAAJA6//+QOgAAmjr//5s6AADAOv//3zoAAPA6////OgAAIDv//1M7AABrO///bzsAAJc7/3+XOwAQmDv/J5g7
        AECYO/9PmDsAcJg7/3eYOwAEmTv/B5k7ACCZO/8jmTsAPJk7/0uZOwBcmTv/X5k7AIiZO/+LmTsAmJk7/5uZOwCkmTv/w5k7
        AACbO///mzsAAKw7//+vOwAAvzv/f787AADAO///HzwAADc8//83PAAAPzz//z88AACgPP//vzwAAMI8///DPAAAyDxf38w8
        Yd/MPP//3zwAAOg8///pPAAA6zz//+s8AID1PP//9TwAAPc8///3PAAA/Dz///w8AID9PP///TwAAP88////PABQBD3/XwQ9
        ALAEPf+/BD0AoAg9/68IPQDUDj3/3w49APAOPf/3Dj0AABw9/38cPQCAHT3/7x09AIAtPf+/LT0A4C09/+8tPQCALz3/vy89
        AAAwPf//Nz0AwFc9//9XPQAAgD3/Abo9AAO6Pf//vz0AAOg9///tPQAA8D3///M9AADqPv//6j4AAIw//wCMPwADjD//A4w/
        APBmQv/5ZkIA+2ZC//xmQgD+ZkL//2ZCAABPRP8/T0QAaKNF/2ijRQBqo0X/aqNFAHujRf97o0UAwOZF///mRQCA50X/v+dF
        AMDqRf//6kUAgOtF/7/rRQDAg0f/P4RHAECIR/9/iEcAAIlH/z+JRwAARFH//0dRABKtUf8XrVEAHK1R/xytUQAAnFL//51S
        AAC/Xv9/v14ACFJf/wlSXwAAAGX/AwBlAAABZf8DAWUArAJl/68CZQAABGX//wdlAAAQZf//H2UAgCFl/08kZQBSJGX/XyRl
        AIAkZf//K2UAADBl//8xZQAIMmX/DzJlADgyZf87MmUAADRl//80ZQBkNWX/ZzVlAAA2Zf//NmUA4Ddl/+c3ZQAAQGX/A05l
        ACBOZf8/TmUAAFBl/wtgZQAQYGX/H2BlAIBgZf//YGUAYGNl/39jZQBAZWX/X2VlAGRlZf9kZWUAZmVl/39lZQBAZmX/X2Zl
        AGRmZf9mZmUAaGZl/39mZQAAaGX//2tlAEBuZf9vbmUAdG5l/39uZQAAeGX//35lAACAZf8DgGUACIBl/z+AZQAAgWX//4dl
        AACQZf//n2UAAMBl/z/AZQBEwGX/R8BlAFTAZf9fwGUAhMBl/4fAZQCkwGX/38BlAADBZf8/wWUAZMFl/2fBZQBswWX/c8Fl
        AHjBZf9/wWUAhMFl/4fBZQCkwWX/38FlAADCZf//yWUAgMtl/6fLZQCsy2X/v8tlAADMZf//z2UAAOBl/7/oZQDI6GX/z+hl
        ANToZf/X6GUA3Ohl/+PoZQDo6GX/8+hlAADpZf//6WUAQOpl/0fqZQBM6mX/f+plAADsZf/j7WUA5u1l/+ftZQDz7WX/9u1l
        APrtZf/67WUA/e1l//3tZQAA7mX///llAAD7Zf8D+2UACPtl///+ZQAIAWf/CwFnABQBZ/8bAWcASAFn/0sBZwBYAWf/WwFn
        AKgBZ/+rAWcAbAJn/28CZwCcAmf/nwJnAKQCZ/+nAmcAvAJn/70CZwDIAmf/1wJnAFQDZ/+PA2cAlANn/58DZwA4BGf/OwRn
        AKgEZ/+rBGcAuARn/7sEZwDgBGf/4wRnACQFZ/8nBWcANAVn/zsFZwCYBWf/mwVnAKgFZ/+rBWcAwAVn/8MFZwD8BWf//wVn
        AEwGZ/9PBmcA3AZn/98GZwCMB2f/jwdnANQHZ//fB2cAAAhn/wsIZwAgCGf/IwhnADQIZ/83CGcARAhn/0cIZwBsCGf/bwhn
        AJwIZ/+fCGcAyAhn/88IZwDcCGf/3whnAAgJZ/8LCWcAGAln/xsJZwBsCWf/bwlnAJgJZ/+bCWcA+Aln/wMKZwAQCmf/Ewpn
        AFQKZ/9XCmcAjApn/48KZwAQC2f/EwtnAKgLZ/+rC2cAtAtn/7cLZwAgDGf/IwxnAFwMZ/9fDGcAYgxn/2MMZwCIDGf/iwxn
        ALgMZ/+7DGcA6Axn/+sMZwAMDWf/Dw1nAHwNZ/9/DWcAxA1n/8cNZwD0DWf/9w1nAFQOZ/9XDmcAhA5n/4sOZwCcDmf/nw5n
        APAOZ//zDmcABA9n/wsPZwAQD2f/Ew9nAGAPZ/9jD2cAyA9n/8sPZwA0EGf/NxBnAFAQZ/9bEGcAbBBn/28QZwB8EGf/fxBn
        ACgRZ/8rEWcAQBFn/0MRZwB4EWf/exFnAIgRZ/+LEWcAoBFn/6MRZwDMEWf/zxFnAOQRZ//nEWcAuhJn/7sSZwDAEmf/wxJn
        ANASZ//XEmcA4BJn/+MSZwAME2f/DxNnACgTZ/8vE2cAQBNn/0sTZwDpE2f/6RNnAOsTZ//rE2cADBRn/w8UZwAgFGf/IBRn
        ACIUZ/8jFGcALhRn/y4UZwBEFGf/RxRnAHAUZ/9zFGcAgBRn/4MUZwCgFGf/oxRnAPgUZ//7FGcAYhVn/2MVZwBmFWf/ZxVn
        AHAVZ/93FWcAjBVn/48VZwCwFWf/sxVnAAAWZ/9fFmcAZBZn/38WZwC8Fmf/vxZnAOQWZ//nFmcA/BZn//8WZwAIF2f/Cxdn
        ADgXZ/87F2cAoBdn/6cXZwCwF2f/sxdnAOQXZ//nF2cAGBhn/xsYZwB0GGf/dxhnAIAYZ/+DGGcAkBhn/5MYZwCwGGf/sxhn
        ALgYZ/+7GGcA3Bhn/98YZwDkGGf/5xhnAPwYZ///GGcACRln/wkZZwAUGWf/KxlnADAZZ/8zGWcAQBln/0cZZwCUGWf/lxln
        AJwZZ/+fGWcA2Bln/9sZZwAAGmf/AxpnAEAaZ/9DGmcATBpn/08aZwCEGmf/hxpnAJwaZ/+jGmcA5Bpn/+caZwDwGmf/8xpn
        AAQbZ/8HG2cADBtn/w8bZwAYG2f/GxtnADgbZ/87G2cAYBtn/2MbZwDUG2f/1xtnAPAbZ//zG2cABBxn/wscZwC4HGf/uxxn
        AMwcZ//PHGcA1Bxn/9ccZwAQHWf/Ex1nABgdZ/8ZHWcAgB1n/4sdZwDsHWf/7R1nABQeZ/8XHmcAYB5n/2MeZwBoHmf/ax5n
        AJQeZ/+XHmcA5B5n/+ceZwDsHmf/7x5nAAAfZ/8DH2cAMB9n/0cfZwCUH2f/lx9nAKAfZ/+jH2cAqB9n/6sfZwDIH2f/yx9n
        APIfZ//zH2cAACBn/zMjZwBoI2f/ayNnAHUjZ/91I2cAdyNn/3cjZwC0I2f/tyNnANwjZ//fI2cAHCRn/x8kZwAkJGf/JyRn
        ADgkZ/9DJGcASCRn/0skZwBgJGf/YyRnAIQkZ/+LJGcAoCRnCKUkZwqlJGf/ryRnAMAkZ//3JGcADCVn/xMlZwAYJWf/GyVn
        ACwlZ/8vJWcANCVn/zslZwBIJWf/SyVnAGQlZ/9rJWcAiCVn/6clZwCsJWf/syVnALwlZ/+/JWcA0CVn/98lZwD8JWf/AyZn
        ACAmZ/8jJmcAKCZn/y8mZwA4Jmf/OyZnAEwmZ/9PJmcAVCZn/1cmZwBcJmf/YyZnAHQmZ/93JmcAhCZn/4cmZwCMJmf/jyZn
        AOAmZ//rJmcA/CZn//0mZwBAJ2f/QydnAFgnZ/9bJ2cAZCdn/2snZwCgJ2f/vydnAMgnZ//rJ2cADChn/y8oZwBYKGf/Wyhn
        AJ4oZ/+fKGcArShn/68oZwDAKGf/wyhnANQoZ//XKGcA3Chn/98oZwDkKGf/AylnADQpZ/83KWcAdCln/3cpZwCMKWf/jyln
        AJQpZ/+bKWcAoCln/6cpZwDcKWf/6ylnAAgqZ/8LKmcAGCpn/xsqZwAgKmf/IypnAEAqZ/9HKmcATCpn/08qZwDoKmf/6ypn
        AGArZ/9rK2cAfCtn/38rZwCEK2f/hytnALgrZ/+7K2cAwCtn/8crZwDQK2f/0ytnANwrZ//jK2cA8Ctn//MrZwA4LGf/Oyxn
        AFAsZ/9TLGcAeCxn/38sZwCQLGf/kyxnAKgsZ/+rLGcAsCxn/8UsZwDHLGf/zyxnAOAsZ//jLGcA7Cxn/z8tZwBILWf/4y1n
        APgtZ//7LWcAAC5n/wMuZwAMLmf/iy5nAJguZ/+3LmcA9C5n//suZwAEL2f/By9nABQvZ/8XL2cAJC9n/ysvZwAwL2f/My9n
        AFAvZ/9TL2cAYC9n/2MvZwBsL2f/by9nAHQvZ/97L2cAiC9n/48vZwDUL2f/1y9nADQwZ/83MGcAXDBn/18wZwCUMGf/nzBn
        AMowZ//LMGcA2DBn//cwZwAMMWf/DzFnABQxZ/8XMWcASDFn/08xZwBgMWf/YzFnAGwxZ/9vMWcAsDFn/7cxZwDFMWf/xTFn
        ACQyZ/8nMmcALDJn/0syZwBsMmf/fzJnAIQyZ/+PMmcArDJn/8syZwDcMmf/+zJnACg0Z/8rNGcASDRn/1c0ZwBgNGf/azRn
        AKA0Z/+nNGcArDRn/7M0ZwC4NGf/uzRnAMQ0Z//HNGcAQDVn/0c1ZwBcNWf/XzVnAGQ1Z/9nNWcAfDVn/341ZwCANWf/kzVn
        ALQ1Z/+3NWcAzDVn/9c1ZwDsNWf/7zVnAPg1Z//7NWcACDZn/ws2ZwAwNmf/MzZnAKA2Z/+nNmcA1DZn/9c2ZwDwNmf/8zZn
        AFA3Z/9TN2cAeDdn/3s3ZwCYN2f/mzdnAKw3Z/+vN2cAzDdn/9M3ZwDkN2f/5zdnAOw3Z//vN2cAFDhn/xc4ZwAgOGf/Izhn
        ADg4Z/8/OGcASDhn/084ZwBeOGf/XzhnAGQ4Z/9rOGcAjDhn/484ZwCYOGf/mzhnALg4Z/+7OGcAyDhn/8s4ZwAMOWf/Dzln
        ADQ5Z/87OWcATDln/085ZwCIOWf/izlnAMQ5Z//HOWcAGDpn/xs6ZwBMO2f/TztnAHA7Z/95O2cAfDtn/4M7ZwCUO2f/lztn
        AKQ7Z/+pO2cALDxn/y88ZwCkPGf/pzxnAOQ8Z//nPGcA7Dxn/+88ZwA8PWf/Pz1nAGg9Z/9rPWcAjD1n/489ZwCYPWf/oz1n
        AKw9Z/+zPWcAvD1n/789ZwAYPmf/Gz5nADU+Z/81PmcANz5n/zc+ZwBIPmf/Wz5nAGA+Z/+HPmcAnD5n/8M+ZwDMPmf/4z5n
        ACA/Z/9bP2cAjD9n/5M/ZwCYP2f/mz9nAKA/Z/+7P2cAwD9n/9M/ZwDwP2f/B0BnABhAZ/9/QGcAjEBn/5NAZwCYQGf/E0Fn
        ADBBZ/9fQWcAZEFn/3NBZwCQQWf/r0FnAMxBZ//PQWcA4EFn/+FBZwAgQmf/I0JnAChCZ/8rQmcAbEJn/29CZwDIQmf/y0Jn
        APBCZ/8LQ2cAZENn/5dDZwCsQ2f/r0NnAMBDZ//DQ2cA1ENn/9dDZwD8Q2f//0NnAEBEZ/9DRGcAWERn/1tEZwBkRGf/Z0Rn
        AIBEZ/+DRGcAEEVn/xNFZwA+RWf/P0VnAAhGZ/8LRmcADkZn/w9GZwCURmf/l0ZnAOBGZ//hRmcA40Zn/+NGZwDsRmf/70Zn
        APxGZ/8DR2cAMUdn/zFHZwBER2f/S0dnAFBHZ/9bR2cAeEdn/4NHZwCQR2f/k0dnAMRHZ//LR2cA6Edn/+tHZwAMSGf/N0hn
        AHBIZ/93SGcAfEhn/4dIZwCsSGf/r0hnALRIZ/+3SGcA4Ehn/+dIZwDpSGf/B0lnAApJZ/8fSWcAMEln/zNJZwB0SWf/e0ln
        AIBJZ/+TSWcAqEln/6tJZwCwSWf/s0lnAMxJZ//TSWcA9Eln//tJZwAYSmf/M0pnADhKZ/8/SmcAUEpn/1NKZwB8Smf/fEpn
        AH5KZ/9/SmcAlEpn/59KZwDMSmf/z0pnAOhKZ//rSmcAUktn/1NLZwBYS2f/X0tnAGhLZ/9zS2cAeEtn/3tLZwCAS2f/g0tn
        AJBLZ/+TS2cAmEtn/5tLZwA8TGf/S0xnAFxMZ/9fTGcA2Exn/+NMZwAcTWf/H01nADRNZ/87TWcAWE1n/1tNZwCETWf/h01n
        AJRNZ/+XTWcA3E1n/99NZwA4Tmf/R05nAHxOZ/9/TmcArE5n/7NOZwDETmf/x05nAOROZ//nTmcAGE9n/x9PZwAkT2f/L09n
        ADhPZ/9HT2cAUE9n/1dPZwCIT2f/i09nALxPZ//XT2cA5E9n/+VPZwAsUGf/L1BnAEhQZ/9LUGcAsFBn/7tQZwDAUGf/w1Bn
        AMhQZ//LUGcA6FBn/+tQZwAEUWf/C1FnABBRZ/8XUWcALFFn/zNRZwBgUWf/Y1FnAHhRZ/97UWcAlFFn/5dRZwCkUWf/p1Fn
        ALhRZ/+5UWcAyFFn/8tRZwDoUWf/61FnADxSZ/8/UmcARFJn/0dSZwBUUmf/V1JnAGhSZ/9rUmcA4FJn/+NSZwDsUmf/71Jn
        ACxTZ/8vU2cANFNn/zdTZwA8U2f/Q1NnAEhTZ/9LU2cAcFNn/3NTZwC0U2f/t1NnAABUZ/8DVGcADFRn/x9UZwAwVGf/M1Rn
        AEBUZ/9DVGcASFRn/0tUZwCqVGf/q1RnACxVZ/8zVWcAVFVn/1dVZwCIVWf/i1VnAJBVZ/+TVWcApFVn/7NVZwC6VWf/u1Vn
        ABxWZ/8jVmcAPFZn/z9WZwDMVmf/B1dnABRXZ/8XV2cAIFdn/yNXZwBgV2f/Y1dnAIRXZ/+HV2cAtFdn/7dXZwDgV2f/41dn
        AARYZ/8XWGcAIFhn/ydYZwA8WGf/Q1hnAEhYZ/9LWGcAYFhn/2NYZwCkWGf/p1hnANRYZ//XWGcAHFln/x9ZZwBgWWf/d1ln
        AJRZZ/+XWWcArFln/69ZZwC4WWf/51lnADRaZ/85WmcAXFpn/19aZwBkWmf/h1pnAJhaZ/+bWmcAqFpn/6taZwCwWmf/s1pn
        ALxaZ//DWmcAJFtn/ytbZwBsW2f/cVtnAIpbZ/+LW2cAmFtn/5tbZwCwW2f/s1tnAMhbZ//LW2cA0Ftn/9dbZwDsW2f/71tn
        APxbZ/8PXGcAMFxn/1NcZwBWXGf/VlxnAFhcZ/9bXGcAbFxn/29cZwB8XGf/f1xnAIRcZ/+HXGcAnFxn/59cZwCkXGf/w1xn
        AOxcZ/8HXWcAHF1n/x9dZwBUXWf/V11nAI5dZ/+PXWcAmF1n/5tdZwC0XWf/t11nAMxdZ//PXWcADF5n/w9eZwAUXmf/F15n
        ACBeZ/8vXmcASF5n/0teZwBYXmf/W15nAHReZ/93XmcAoF5n/6NeZwDIXmf/y15nADRfZ/83X2cARF9n/0dfZwBYX2f/X19n
        AIBfZ/+DX2cAiF9n/5NfZwCYX2f/m19nANhfZ//fX2cA7F9n//9fZwAIYGf/C2BnAHxgZ/9/YGcAiGBn/4tgZwCYYGf/22Bn
        AOBgZ//hYGcACGFn/x9hZwAkYWf/K2FnADhhZ/89YWcAQGFn/0thZwBwYWf/d2FnAJBhZ/+XYWcAvGFn/8NhZwDlYWf/5WFn
        AABiZ/8BYmcAKGJn/zNiZwA4Ymf/O2JnAFBiZ/9TYmcAWGJn/2diZwB8Ymf/f2JnAIhiZ/+TYmcApGJn/6tiZwC0Ymf/t2Jn
        AMRiZ//HYmcA2GJn/+tiZwDwYmf//2JnADVjZ/81Y2cAN2Nn/ztjZwA+Y2f/PmNnAGhjZ/9rY2cAdGNn/3tjZwCYY2f/m2Nn
        ANxjZ//fY2cA6GNn/+9jZwAAZGf/A2RnACBkZ/8jZGcAKGRn/ytkZwAwZGf/O2RnAD5kZ/8+ZGcAQGRn/0NkZwBYZGf/W2Rn
        AHRkZ/93ZGcAkGRn/5NkZwDsZGf/82RnAPhkZ///ZGcACGVn/w9lZwA8ZWf/P2VnAHhlZ/9/ZWcAkGVn/5dlZwC0ZWf/u2Vn
        AExmZ/9TZmcAqGZn/69mZwC0Zmf/y2ZnANBmZ//XZmcADGdn/xNnZwAkZ2f/J2dnAEhnZ/9LZ2cAvGdn/79nZwDIZ2f/z2dn
        ANxnZ//rZ2cA+Gdn/wdoZwAkaGf/K2hnAEBoZ/9DaGcAaGhn/2toZwCYaGf/m2hnALxoZ/+/aGcA/Ghn/wdpZwAMaWf/E2ln
        ADxpZ/8/aWcAdGln/3dpZwCFaWf/h2lnALRpZ/+7aWcAyGln/89pZwDcaWf/32lnACRqZ/8vamcAPGpn/z9qZwBEamf/R2pn
        AGBqZ/9jamcAeGpn/3tqZwCAamf/h2pnAKBqZ/+jamcAxGpn/8dqZwDKamf/ympnANRqZ//XamcA/Gpn/wNrZwAca2f/I2tn
        ACxrZ/8va2cASGtn/0trZwBsa2f/b2tnAKRrZ/+ra2cAvGtn/8NrZwDQa2f/32tnADRsZ/83bGcAoGxn/6dsZwDEbGf/x2xn
        ANBsZ//XbGcA4Gxn/+NsZwD0bGf/92xnABRtZ/8XbWcAMG1n/zNtZwBYbWf/W21nAPhtZ//7bWcAXG5n/19uZwB0bmf/d25n
        AIRuZ/+LbmcAmG5n/59uZwC8bmf/v25nAMxuZ//PbmcAQG9n/0NvZwCsb2f/r29nAPxvZ///b2cASHBn/0twZwBYcGf/X3Bn
        AGxwZ/93cGcAjHBn/49wZwAEcWf/B3FnAJBxZ/+TcWcA3HFn/99xZwDocWf/73FnAARyZ/8HcmcAHHJn/x9yZwBEcmf/R3Jn
        AGRyZ/9ncmcAlHJn/5dyZwCccmf/nXJnALByZ/+zcmcA1HJn/9dyZwDscmf/83JnABNzZ/8Tc2cANHNn/zdzZwBEc2f/R3Nn
        AFxzZ/9fc2cAeHNn/3tzZwCUc2f/l3NnAPhzZ//7c2cAKHRn/yt0ZwBMdGf/T3RnAFx0Z/9fdGcAeHRn/3t0ZwCAdGf/g3Rn
        AIp0Z/+LdGcAlnRn/5Z0ZwC4dGf/u3RnANx0Z//ndGcAEHVn/xN1ZwBJdWf/S3VnAFh1Z/9bdWcAvHVn/791ZwDcdWf/33Vn
        ADR2Z/9LdmcAWHZn/1t2ZwDUdmf/23ZnAPh2Z//7dmcAHHdn/x93ZwBzd2f/c3dnAJx3Z/+fd2cAtHdn/7d3ZwDId2f/y3dn
        ADR4Z/83eGcASHhn/0t4ZwBYeGf/W3hnAGB4Z/9neGcAjHhn/494ZwDEeGf/x3hnAOB4Z//jeGcANHln/zd5ZwCgeWf/p3ln
        APp5Z//6eWcA/Hln//95ZwAwemf/M3pnAMB6Z//DemcA8Hpn//N6ZwAEe2f/B3tnADh7Z/87e2cAWHtn/197ZwB0e2f/d3tn
        ALB7Z/+ze2cAyHtn/9d7ZwAYfGf/G3xnADB8Z/8zfGcAQHxn/0N8ZwDUfGf/23xnABR9Z/8XfWcALH1n/y99ZwCEfWf/h31n
        AKR9Z/+nfWcAxH1n/8d9ZwDsfWf/731nAPl9Z//7fWcAAH5n/wN+ZwAQfmf/E35nACx+Z/8vfmcAfH5n/4d+ZwCEgmf/h4Jn
        AKCCZ/+jgmcA5IJn/+eCZwAUg2f/F4NnACSDZ/8ng2cAioNn/4uDZwCYg2f/m4NnAKiDZ/+rg2cA4INn/+eDZwDwg2f/84Nn
        ABaEZ/8XhGcAMIRn/zOEZwA8hGf/U4RnAGiEZ/97hGcAoYRn/6GEZwC8hGf/v4RnANCEZ//XhGcADIVn/w+FZwAohWf/K4Vn
        AICFZ/+DhWcA6IVn/+uFZwDEhmf/x4ZnAOiGZ//phmcAUIdn/1OHZwB8h2f/f4dnAJSHZ/+Xh2cAnIdn/6eHZwCwh2f/s4dn
        ALiHZ/+7h2cAwIdn/8eHZwDsh2f/74dnAICIZ/+DiGcA6Ihn/+uIZwA6iWf/PIlnAEyJZ/9PiWcAiIln/4mJZwC0iWf/t4ln
        AOyJZ//viWcAAopn/wOKZwCGimf/h4pnANCKZ//RimcA3Ipn/92KZwD4imf/+YpnABaLZ/8Xi2cAXItn/12LZwCGi2f/h4tn
        AKyLZ/+ti2cAzItn/82LZwDUi2f/1YtnAA6MZ/8PjGcAjIxn/42MZwCQjGf/kYxnAMCMZ//BjGcACo1n/wuNZwA6jWf/O41n
        AICNZ/+BjWcAuo1n/7uNZwDyjWf/841nAByOZ/8djmcAOo5n/zuOZwBSjmf/U45nAGCOZ/9hjmcAeo5n/3uOZwCAjmf/gY5n
        AJqOZ/+djmcArI5n/62OZwC0jmf/tY5nALqOZ/+7jmcA6o5n/+uOZwDujmf/745nAPiOZ//5jmcAEI9n/xOPZwBKj2f/S49n
        AHiPZ/95j2cAfI9n/32PZwCEj2f/h49nAK6PZ/+vj2cA5I9n/+WPZwApkGf/KZBnAEKQZ/9DkGcARpBn/0mQZwCIkGf/iZBn
        AJ6QZ/+fkGcAKpFn/yuRZwBdkWf/XZFnAGKRZ/9jkWcAvJFn/72RZwBIkmf/SZJnAFuSZ/9bkmcAfpJn/3+SZwCKkmf/i5Jn
        AOySZ//tkmcAfJNn/32TZwDOk2f/z5NnAK6UZ/+vlGcABpVn/weVZwARlWf/EZVnACyVZ/8tlWcA0pVn/9OVZwDWlWf/15Vn
        ANyVZ//dlWcA8pVn//eVZwAKlmf/C5ZnABiWZ/8ZlmcAQpZn/0OWZwBIlmf/SZZnAHqWZ/97lmcAfpZn/4OWZwCSlmf/k5Zn
        AKSWZ/+llmcArJZn/62WZwDIlmf/yZZnANiWZ//ZlmcA9JZn//WWZwCOl2f/j5dnAJSXZ/+Vl2cAnpdn/5+XZwAcmGf/H5hn
        ADiYZ/85mGcATJhn/02YZwB4mGf/e5hnAJiYZ/+ZmGcAqJhn/6mYZwC6mGf/u5hnAMCYZ//BmGcAyJhn/8mYZwDQmGf/0Zhn
        AOCYZ//hmGcA+phn//uYZwBymWf/c5lnAHqZZ/97mWcAhJln/4WZZwCSmWf/k5lnAKCZZ/+hmWcAEppn/xOaZwAemmf/IZpn
        ACiaZ/8pmmcAQppn/0OaZwCimmf/pZpnAKiaZ/+pmmcADptn/w+bZwAim2f/I5tnADCbZ/8xm2cATJtn/02bZwBlm2f/ZZtn
        ANabZ//Xm2cAHJxn/x2cZwBEnGf/RZxnAGicZ/9pnGcAnpxn/5+cZwCunGf/r5xnALqcZ/+7nGcA5Jxn/+WcZwAenWf/H51n
        AK6dZ/+vnWcA1J1n/9WdZwDqnWf/651nAP6dZ/8BnmcACJ5n/wmeZwAQnmf/EZ5nAMieZ//JnmcA4J5n/+GeZwB8n2f/fZ9n
        AIafZ/+Hn2cAjp9n/4+fZwAgoGf/I6BnAHCgZ/9zoGcA9KBn//WgZwD+oGf//6BnAA6hZ/8PoWcAZqFn/2ehZwDQoWf/0aFn
        ANyhZ//doWcA/qFn//+hZwAKomf/C6JnACCiZ/8homcAdKJn/3WiZwAco2f/HaNnACCjZ/8ho2cALqNn/y+jZwBKo2f/S6Nn
        ALSjZ/+1o2cABKRn/wWkZwAgpGf/IaRnACikZ/8rpGcAQKRn/0GkZwBMpGf/TaRnALKkZ/+zpGcALKVn/y2lZwA0pWf/NaVn
        AFKlZ/9TpWcAbqVn/2+lZwAUpmf/FaZnADKmZ/83pmcAVKZn/1WmZwCKpmf/i6ZnAACnZ/8Bp2cAJKdn/yWnZwBkp2f/Zadn
        AGKoZ/9jqGcAqqhn/6uoZwAyqWf/M6lnAD6pZ/8/qWcAbKln/22pZwCiqWf/o6lnAMqpZ//LqWcABKpn/wWqZwCGqmf/h6pn
        ANSqZ//VqmcAIKtn/yGrZwCmq2f/pqtnANarZ//Xq2cAIKxn/yGsZwCgrGf/oaxnAGatZ/9nrWcAtq1n/7mtZwBermf/X65n
        AHKvZ/9zr2cAdq9n/3evZwDFr2f/xa9nADSwZ/81sGcA3rBn/9+wZwD0sGf/9bBnAByxZ/8dsWcALLFn/y2xZwBHsWf/R7Fn
        AIixZ/+IsWcAorFn/6OxZwDwsmf/8bJnAEyzZ/9Ps2cAbLRn/2y0ZwDitGf/47RnAOq1Z//rtWcAGrdn/xu3ZwBCt2f/Q7dn
        AHq3Z/99t2cALrhn/y+4ZwA8uGf/PbhnAE65Z/9RuWcABLpn/wW6ZwBsumf/bbpnAKK6Z/+iumcA5Lpn/+W6ZwBcvWf/Xb1n
        AJi9Z/+bvWcAFL5n/xW+ZwBHvmf/R75nAGi+Z/9pvmcAdL5n/3e+ZwB6vmf/e75nAGa/Z/9nv2cA8r9n//O/ZwAAwGf/H8Bn
        ADDAZ/87wGcAVMBn/3PAZwCAwGf/k8BnAKTAZ/+nwGcAvMBn/7/AZwDQwGf/28BnAPzAZ///wGcAKMFn/y/BZwB4wWf/e8Fn
        AIzBZ/+PwWcAoMFn/6PBZwC8wWf/w8FnANTBZ//vwWcAEMJn/xPCZwBow2f/a8NnAHDDZ/9zw2cAmMNn/5vDZwCgw2f/o8Nn
        AEDEZ/9DxGcASMRn/0vEZwBYxGf/Y8RnAKjEZ/+rxGcAAMVn/wPFZwDkxWf/58VnABTGZ/8XxmcAPMZn/0PGZwBIxmf/S8Zn
        AHzGZ/9/xmcAnMZn/5/GZwC0xmf/t8ZnAMTGZ//HxmcA2MZn//fGZwCkx2f/p8dnAMTHZ//Hx2cA5Mdn/+fHZwD4x2f//8dn
        ADTIZ/83yGcAQMhn/0fIZwCIyGf/w8hnANzIZ/8XyWcAHMln/0PJZwBMyWf/e8lnAJjJZ/8vymcAOMpn/zzKZwA+ymf/Rcpn
        AEjKZ/+TymcAmMpn/5jKZwCaymf/z8pnANTKZ//XymcA5Mpn/+fKZwDsymf/I8tnAGDLZ/+Dy2cAjMtn/4/LZwCky2f/q8tn
        AMDLZ//Dy2cAyMtn/8vLZwDUy2f/28tnABjMZ/8bzGcASMxn/0vMZwBYzGf/W8xnAHDMZ/9zzGcAiMxn/5vMZwDEzGf/x8xn
        ANjMZ//ZzGcA6Mxn/+/MZwAEzWf/B81nACjNZ/8vzWcANM1n/zfNZwBszWf/b81nAHTNZ/93zWcAiM1n/4vNZwCizWf/os1n
        ALzNZ//LzWcA7M1n/+/NZwD4zWf/A85nACzOZ/8vzmcAlM5n/5fOZwBoz2f/a89nALjPZ//Xz2cA3M9n/9/PZwDkz2f/689n
        AAzQZ/8T0GcAHNBn/x/QZwAo0Gf/M9BnAHDRZ/9z0WcAiNFn/4vRZwDI0Wf/y9FnANDRZ//T0WcA2NFn/9vRZwBg0mf/Y9Jn
        AJzSZ/+/0mcA2NJn/9vSZwAs02f/L9NnAGDTZ/9j02cAnNNn/5/TZwCk02f/p9NnANzTZ//j02cA+NNn//vTZwAA1Gf/D9Rn
        ACzUZ/8z1GcAVNRn/1fUZwBk1Gf/Z9RnAGzUZ/9v1GcAlNRn/5fUZwCk1Gf/p9RnAMTUZ//L1GcA/NRn///UZwAo1Wf/Y9Vn
        AITVZ/+/1WcAxNVn/8fVZwDi1Wf/49VnAOjVZ//p1WcAMNZn/zPWZwBU1mf/V9ZnANTWZ//X1mcA8NZn//fWZwAc12f/J9dn
        ACzXZ/8v12cAZNdn/2fXZwBs12f/b9dnAHTXZ/9712cAjNdn/4/XZwAE2Gf/L9hnAEDYZ/9D2GcAbNhn/2/YZwCI2Gf/i9hn
        AJjYZ/+d2GcA4Nhn/+PYZwDw2Gf/P9lnAKjZZ/+r2WcAtNln/8/ZZwAI2mf/F9pnABzaZ/9b2mcAstpn/7PaZwDA2mf/29pn
        ABjbZ/8n22cAQNtn/0PbZwBU22f/Z9tnALDbZ/+z22cAuNtn/7vbZwAw3Gf/Q9xnAFzcZ/9v3GcAdNxn/5vcZwCg3Gf/y9xn
        APDcZ//33GcAWN1n/1vdZwBg3Wf/z91nAADeZ/8T3mcAGN5n/+veZwDw3mf/995nABDfZ/9332cAfN9n/4ffZwCM32f/t99n
        ALzfZ/8D4GcAKOBn/y/gZwA84Gf/P+BnANzgZ//r4GcAEuFn/xLhZwAQ4mf/E+JnACjiZ/8r4mcAOeJn/z/iZwBQ4mf/U+Jn
        AHTiZ/914mcAhOJn/4fiZwCc4mf/n+JnALTiZ/+34mcAxOJn/8fiZwAw42f/M+NnAEjjZ/9T42cAZONn/2fjZwB442f/e+Nn
        AITjZ/+L42cAxONn/8fjZwDM42f/z+NnANTjZ//X42cA5ONn/+fjZwAM5Gf/D+RnAFjkZ/9b5GcAiORn/4vkZwCg5Gf/o+Rn
        ALDkZ/+z5GcAzORn/9PkZwDk5Gf/6+RnABTlZ/8X5WcAiOVn/4vlZwCU5Wf/l+VnAKzlZ/+v5WcA1OVn/9/lZwDk5Wf/5+Vn
        AOzlZ//z5WcAAOZn/wPmZwAc5mf/H+ZnACzmZ/8v5mcAYOZn/2PmZwBu5mf/b+ZnAMTmZ//P5mcA1OZn/9fmZwDs5mf/7+Zn
        ABDnZ/8X52cAQOdn/0fnZwC052f/t+dnALnnZ/+752cA9Odn//fnZwAE6Gf/B+hnAJDoZ/+T6GcApuhn/6foZwC86Gf/v+hn
        AATpZ/8H6WcALOln/y/pZwA06Wf/N+lnAGjpZ/9r6WcAgOln/4PpZwCI6Wf/i+lnAKLpZ/+j6WcAsuln/7LpZwDk6Wf/5+ln
        AADqZ/8D6mcAFOpn/xfqZwA46mf/O+pnAIDqZ/+D6mcArOpn/6/qZwC06mf/t+pnAPTqZ//36mcAMOtn/zPrZwA462f/P+tn
        AFDrZ/9T62cAVetn/1XrZwBX62f/V+tnAGTrZ/9n62cAgOtn/5frZwC462f/u+tnAMDrZ//D62cAyOtn/8vrZwDc62f/Y+xn
        AHTsZ/917GcAeOxn/3vsZwC47Gf/u+xnANzsZ//f7GcA6Oxn/+vsZwDw7Gf/+uxnAPzsZ/8P7WcAGO1n/x/tZwBE7Wf/R+1n
        AFjtZ/9b7WcAmO1n/5vtZwCw7Wf/B+5nABLuZ/8r7mcALu5n/zvuZwBY7mf/Y+5nAITuZ/+H7mcAjO5n/5PuZwCY7mf/me5n
        AKDuZ/+/7mcAxO5n/8fuZwDM7mf/z+5nAPzuZ///7mcALO9n/y/vZwBE72f/R+9nAJjvZ/+f72cAtO9n/7vvZwDA72f/x+9n
        AMzvZ//T72cA4O9n/+PvZwD072f/9+9nABDwZ/8T8GcAJPBn/yfwZwAq8Gf/K/BnAEjwZ/9L8GcAVPBn/1fwZwB88Gf/f/Bn
        AKzwZ/+v8GcAvPBn/7/wZwDJ8Gf/y/BnAPTwZ//38GcADPFn/w/xZwBc8Wf/Y/FnAKDxZ/+j8WcArPFn/63xZwC48Wf/v/Fn
        ANzxZ//f8WcAQPJn/0PyZwCA8mf/g/JnAKDyZ/+j8mcAqPJn/7PyZwDI8mf/y/JnANTyZ//X8mcA3PJn/9/yZwDw8mf/8/Jn
        AIjzZ/+L82cA/PNn///zZwAQ9Gf/E/RnABr0Z/8b9GcAOvRn/1f0ZwB39Gf/d/RnAKT0Z/+n9GcA6PRn/+v0ZwD89Gf///Rn
        ABf1Z/8X9WcANPVn/zf1ZwA89Wf/P/VnAFD1Z/9T9WcAfPVn/4P1ZwAI9mf/D/ZnAHj2Z/9/9mcAhPZn/4f2ZwCY9mf/m/Zn
        AKj3Z/+z92cAv/dn/7/3ZwDI92f/y/dnANT3Z//X92cAAPhn/wH4ZwBA+Gf/Q/hnAGT4Z/9n+GcAfPhn/3/4ZwCY+Gf/m/hn
        AKj4Z/+r+GcAwPhn/8P4ZwDU+Gf/1/hnAOD4Z//j+GcACPln/w/5ZwA0+Wf/N/lnAID5Z/+D+WcAiPln/4v5ZwCQ+Wf/k/ln
        AKT5Z/+z+WcAvPln/8P5ZwD0+Wf/9/lnAPz5Z///+WcAIPpn/yP6ZwBo+mf/a/pnAHz6Z/9/+mcAtPpn/7f6ZwDA+mf/w/pn
        ANj6Z//b+mcA4Ppn/+P6ZwDs+mf/7/pnAPj6Z///+mcAIPtn/yP7ZwBU+2f/V/tnAGD7Z/9j+2cAfPtn/3/7ZwCB+2f/gftn
        AIP7Z/+D+2cAoPtn/6P7ZwDA+2f/w/tnAMz7Z//P+2cA8Ptn//P7ZwAc/Gf/H/xnACT8Z/8n/GcAQPxn/0P8ZwBg/Gf/Y/xn
        AGj8Z/9r/GcArPxn/6/8ZwDM/Gf/0/xnAOj8Z//r/GcA+Pxn//v8ZwAE/Wf/B/1nADz9Z/8//WcAzP1n/8/9ZwDc/Wf/4/1n
        AOj9Z//r/WcACP5n/wv+ZwAU/mf/F/5nAED+Z/9H/mcATP5n/0/+ZwBw/mf/c/5nALD+Z/+z/mcAvP5n/7/+ZwBE/2f/R/9n
        AFj/Z/9f/2cAiP9n/4//ZwC4/2f/u/9nAMj/Z//L/2cA1P9n/9f/ZwDk/2f/5/9nAGzAaP9uwGgAAABq/wAAagACAGr/HwBq
        ACwAav8vAGoAQABq/38AagAAAmr/nQJqAKACav9TA2oAWANq//8JagAAC2r//y9qAEAwav9/MGoAADJq//8yagAANGr//z9q
        AABKav+/S2oAyEtq//9LagAAUGr//19qAABsav//f2oAAOBq///vagAA9G3///RtAAAGbv//B24AABBu//8TbgAoIm7/LyJu
        AAAobv8QKm4AEipu//8rbgAMLG7/DyxuAJAsbv+fLG4AADBu//8wbgAAM27//zVuAAA4bv//QW4AAEhu//9JbgAAS27/P0xu
        AIRMbv+HTG4AnExu/59MbgC4TG7/u0xuAMBMbv9/TW4AAFBu//9bbgBEXG7/R1xuACBdbv8/XW4AAF5u//9/bgAAmG7//51u
        ACClbv8/pW4AAKZu//+nbgDArG7/L61uAECtbv9/rW4AwK1u/9+tbgAAsG7//99uAADkbv//524AIOhu/z/obgAA7G7//+1u
        AADwbv//P28AAEJv/wdCbwAMQm//E0JvABxCb/8nQm8ALEJv/y9CbwA0Qm//N0JvADxCb/+yQm8AtEJv/79CbwDAQ2//z0Nv
        AEBEb/9fRG8AAEhv//9PbwAAVW///1VvAPhcb///XG8AAHBv//91bwDIdm//z3ZvAEB3b/+fd28AAHhv//98bwAAfm///6dv
        AACqb///qm8AAKxv//+3bwAAum///7tvAADAb///128AHN1v/xzdbwCA3W///95vAATfb/8H328ADN9v/xPfbwDw32//899v
        APjfb//7328AAOBv///nbwBg62//f+tvAJzrb/+/628AAABw//9DcADeSXD/3klwAABKcP//S3AAAFBw//9ncACAbXD//21w
        AABvcP//dXAAAHpw//+EcAAwiXD/N4lwAADAcP//w3AAAOBw//8JcQDAC3H/3wtxAAAMcf//EnEA6BVx/+8VcQAAGHH//xtx
        AAAfcf//H3EAACxx//8zcQCgNHH/vzRxAOQ0cf/nNHEAADZx/387cQDgO3H/4ztxAAA+cf//gXEAYIJx/3eCcQAAhHH//49x
        ACjAcf8pwHEAAMJx///DcQBkxXH/Z8VxAADIcf//ynEAAMxx///PcQBg0HH//9FxAADUcf8/1HEAZNRx/2fUcQC41HH/v9Rx
        AADVcf9/1XEAANZx///XcQAA2nH///txAAAccv+/HHIAwRxy/8IccgDFHHL/xxxyAMkccv/JHHIAyxxy/8sccgDNHHL/0hxy
        ANgccv/ZHHIA3Bxy/98ccgDhHHL/4RxyAOYccv/mHHIA6Bxy/+gccgDrHHL/7RxyAO8ccv//HHIAQB9y/0cfcgAANnL//zdy
        AAA8cv//RHIAQE9y/39PcgAAUHL//2tyAABucv8PbnIAQG5y/39ucgAAb3L/H29yAKBvcv+zb3IAvm9y/79vcgAEcHL/DXBy
        ABBwcv8RcHIAFHBy/+RwcgDmcHL/53ByAOpwcv/rcHIA8HBy//FwcgD1cHL/9XByAPdwcv/5cHIA+3By//1wcgAAcXL/h3Fy
        AIxxcv/vcXIA8nFy//JxcgD2cXL/f3dyAMB3cv/Hd3IAzHdy//93cgAAhHL//4RyAACHcv//h3IAAIpy//+LcgBAjXL/R41y
        AFCNcv9XjXIAgI1y/7+NcgCIjnL/j45yAADEcv//xXIA+MZy///GcgAA0HL///9yAAAYc///HXMAQB9z/08fcwAAIHP//yNz
        ADgqc/87KnMAACxz//8/cwBARXP/T0VzAABUc/8/VHMAwFVz//9VcwAAZHP//2tzAAB4c///e3MAEHxz/x98cwAAlHP//59z
        AECmc/9fpnMAAKhz//+vcwAAtHP//7dzAAC7c/8Pu3MAAL5z///vcwAIAHT/DwB0ABgAdP8fAHQAAAF0//8LdAAADXT//w10
        AAAQdP//H3QAADJ0/w8ydAAANHT//zl0AIA6dP+POnQA0Dp0/986dAAAPHT//z90AABCdP9/QnQAiER0/49EdACwRHT/t0R0
        AABFdP9/RnQAAEx0//9PdAAAVXT//1V0AJBZdP+fWXQAUFp0/19adAC4WnT/v1p0AABfdP//X3QAAHB0//91dAAAgHT//8B0
        ABDBdP8/wXQAsMF0/7fBdAAAwnT/DsR0ABDEdP//xHQAoMV0/6fFdAAAxnT/l8d0AADMdP9/zHQAAM10///NdAAAz3T//9N0
        AKDUdP+v1HQALNV0/yzVdAAu1XT/L9V0AEDVdP//1XQAINZ0/0/WdACA1nT//9t0AADgdP//73QAAPJ0///5dAAA/HT///10
        AGj+dP9v/nQAgP50///+dACA/3T///90AAAIdf//D3UAABV1//8tdQAAMHX//zJ1AIAzdf//M3UAMDV1/z81dQCwNXX/vzV1
        AAA5df9/OnUAADt1//9JdQBASnX/X0p1AIBKdf//X3UAAGR1//9ldQAQZ3X/H2d1AChndf8vZ3UASGd1/09ndQCAZ3X/j2d1
        AKhodf+vaHUAAGp1//9rdQAAcHX//3d1AEB4df9/eHUAlHh1/5d4dQCkeHX/p3h1ALh4df+/eHUAxHh1/8d4dQDQeHX/23h1
        APh4df/HeXUAgHp1//96dQAAfHX/v4Z1ANSGdf/VhnUA2oZ1/9uGdQDehnX/34Z1AOiGdf//v3UAABh2/yMadgAoGnb/Nxp2
        AEAadv9nGnYAcBp2/4MadgCFGnb/jxp2AKAadv+vGnYAvBp2//8adgAAHHb//x92AABAdv//QnYAcEN2/39DdgAASHb//1F2
        AABUdv//VXYAIFh2//9ZdgDwW3b//1t2ABBmdv8nZnYApGd2/7NndgAAcHb//352AIB/dv+ff3YAAIR2//+HdgAAkHb//5N2
        AACydv//snYAALR2//+4dgAAunb//7x2AAC+dv8PwXYAMMF2/zfBdgBgwXb/38J2AOPCdv/jwnYA8MJ2//fCdgAAw3b//8d2
        AADKdv//z3YAANR2///VdgDA13b//9d2AADgdv//5nYAAO92///vdgAA8nb///J2AAD0dv8fAncAgAJ3//8HdwAACnf/fwp3
        AIgPd/+PD3cAABB3//8QdwDAEnf/1xJ3AOASd///F3cAQBt3/78bdwDQG3f/7xt3ABwcd/8cHHcA8Bx3//8ddwAwHnf/Px53
        AMAfd//fH3cAACB3/08odwCAKHf/Hyp3AIAqd/+PKncA4Cp3//8qdwAALHf//y13AAAwd///N3cAADl3//86dwCAO3f//z53
        ACA/d/8/P3cA0Et3/99LdwAATnf//1B3ANBSd//fUncAAFR3//9bdwAAYHf//2d3AABsd///bXcAAHB3//+TdwCglHf/v5R3
        AMCXd///l3cAyKB3/8+gdwB4oXf/h6F3AJChd/+XoXcAoKF3//+ndwAAsHf//793AADod///6XcAgOt3/7/rdwAA+Hf///t3
        AGD8d/9n/HcA8Px3//r8dwD8/Hf//fx3AP/8d///D3gAABh4//8beAAAHnj//zF4AAA0eP//N3gAAEB4//9HeAAgSHj/P0h4
        AIBIeP//SHgAAEx4//9XeAAIWHj/D1h4AABaeP//XHgAAF54//9feAAAgHj//4d4ABCIeP8XiHgAgIh4/7+IeAAAiXj/f4l4
        AICPeP+fj3gAAMB4////eAAIAHn/HwB5AAAEef//BXkAAAh5//8reQAALnn/Py55AEwuef9PLnkAgC55/4cueQCNLnn/jS55
        AKAuef//MXkACDJ5/w8yeQAAM3n//zN5AKA0ef+/NHkA0DR5//80eQCwNnn/tzZ5AAA3ef8/N3kAADh5/386eQCIOnn/pzp5
        AAA7ef8lO3kAJzt5/2M7eQBlO3n/aTt5AGs7ef93O3kAeTt5/3k7eQB7O3n/ezt5AH07ef+LO3kAjTt5//8/eQAARHn//0d5
        AABMef//TXkAgE95/79PeQAAWXn//1l5AGhbef9vW3kAgGR5/z9leQDQZXn/32V5AADAef//x3kAwMh5/8fIeQAAyXn//8l5
        AADMef//z3kAAOB5///veQAA+Hn///t5AAD/ef///3kAQAB6/38AegCgAHr/7wB6AAAEev//B3oANAh6/zcIegA5CHr/PQh6
        AD8Iev8/CHoARAh6/0cIegBMCHr/UQh6AHQIev93CHoAwAh6//8JegCBCnr/gQp6AIMKev+FCnoAiAp6/4kKegCkCnr/wwp6
        AMgKev/LCnoAzQp6/9sKegDkCnr/8wp6AAALev9/C3oAAAx6/5QOegCWDnr/mQ56AJsOev+bDnoAnQ56//8OegAAMHr/PzF6
        AAAzev//M3oAAEB6//9hegAAZnr/D2Z6AEBmev9fZnoAAHB6/3lwegB9cHr/MXF6ADNxev9Dc3oARnN6/0hzegBKc3r//3N6
        AAB3ev//d3oAZIB6/2eAegB4gHr/f4B6AACIev//j3oAgJB6//+QegDAmHr//5h6AACcev//n3oAALx6///DegAAxnr//8Z6
        ACjIev8vyHoAQMh6/3/IegAwyXr/P8l6AADMev//z3oAAOB6///3egAY+Hr/H/h6ADD4ev8/+HoAQP96/0f/egCAAHv/vwB7
        AAAEe///D3sAgDF7/8IxewDEMXv/8DF7APIxe//zMXsA9TF7//UxewD4MXv//zF7AKAye/+/MnsAADR7/786ewDgOnv//z57
        AABAe/8HYnsADGJ7/w9iewAYYnv/f2J7AIBje/+kY3sApmN7/x9kewAAZXv//2V7AABne/9/Z3sAWGx7/1lsewCCbHv/j2x7
        ANBse//fbHsAAHB7//+HewBYiHv/W4h7AACJe///i3sAAJB7//+vewA8sHv/P7B7AFCwe/9fsHsAALF7//+/ewAAxHv//8V7
        AIDHe///x3sAAM57///PewAA6Hv//+t7AADye/9/8nsAwPJ7/8fyewAA9Hv///d7AAD5e///+XsANP17/zX9ewBg/nv/Z/57
        AEAGfP9/BnwAAA58//8RfAAgFHz/bxR8AIAUfP/fFHwA8BR8//8UfAAgFXz/PxV8AFAVfP9/FXwAkBV8/78VfADQFXz//xd8
        AMAcfP9/HXwAAB98//8ffABwKHz/3yh8APAofP/zKHwAACp8//8qfAAAL3z/Py98AABAfP9/QnwAAEN8//9DfAAQRHz/H0R8
        AEBEfP9/RHwAAEV8//dHfAD6R3z/+0d8AP5HfP//T3wAAFh8//9ffAAIbHz/D2x8AChsfP8vbHwAYG18/2dtfAAAcHz//3d8
        AAB+fP//h3wAgJN8//+TfACJlnz/iZZ8AACXfP//mHwAAKB8//+nfAAArHz//698AADAfP//wXwAAMR8///EfAA4xXz/P8V8
        AADIfP//z3wAANx8/7/wfAAA8nz///J8AMDzfP//83wAAPh8/3/4fAAA+Xz///t8AAD+fP8//nwAwB99//8vfQCAOn3//zp9
        AIA9ff8/Pn0AAEB9/xddfQAcXX3//2J9AABoff//f30AAKl9//+pfQAAq33//6t9AADQff8/0H0AANJ9///TfQAA1X3/f9V9
        AGDWff9/1n0AANd9/z/XfQAA2H3//999AID+ff///n0AAGyA//9sgAAAHIH//xyBAADMgf//zIEAANOB///TgQAA6IT//+iE
        AIbthP+G7YQA8DGG//MxhgAAr4b//6+GADs7if87O4kAWDuJ/1s7iQBI/Ir/SfyKAE78iv9P/IoAYPyK/2D8igB2/Ir/d/yK
        AKL8iv+j/IoAOAWL/z8FiwBQBYv/UwWLAFwFi/9fBYsAgAWL/4MFiwCgBYv/owWLAMAFi//DBYsAzAWL/88FiwDUBYv/1wWL
        APQFi//3BYsAAAmL//8JiwAAgYv//4GLAACUi///lIsAAJuL//+biwAAn4v/K5+LADSfi/91n4sAeJ+L//+fiwAAqov//6qL
        AACwi///sIsAALeL/2O3iwBlt4v/0beLANO3i///t4sAALqL//+6iwAAvYv/fr2LAIC9i///vYsAAMSL/z/GiwBCxov//9eL
        AADZi///2YsAANuL///diwAA4Iv//+CLAADii///44sAAEuM//9LjAAAj4z//4+MAACzjP//s4wAAM2M///PjAAA0oz/D9KM
        ABHSjP8S0owAFNKM///SjAAA4Iz//+CMAADtjP//7YwAAPCM///wjAAA84z///OMAAD2jP//9owAAPmM///6jAAA/4z///+M
        AMxWjv/7Vo4A/1aO//9WjgAAQI///0CPAAAAkP//AJAAAAeQ//8HkAAADJD//wyQAJMkkP+TJJAAQDCQ/0MwkABYMJD/WzCQ
        AJwwkP+fMJAAtDCQ/7swkADMMJD/1zCQAAA0kP//NJAABE+Q/wVPkAAKT5D/C0+QABxPkP8dT5AAKk+Q/ytPkAA2T5D/N0+Q
        AFRPkP9VT5AAlE+Q/5VPkAAAe5D//3uQAAD/kP///5AARw6R/0sOkQBRDpH/Ug6RAFQOkf9UDpEAVg6R/1YOkQBYDpH/WA6R
        AFoOkf9aDpEAwDiS//84kgA4xJL/O8SSAETEkv9LxJIAXMSS/1/EkgBwxJL/d8SSAHzEkv9/xJIAT96S/0/ekgBR3pL/Ud6S
        AF7ekv9e3pIAhE6T/4ROkwCGTpP/hk6TAABGlP//RpQAQCmV/38plQDQKZX/3ymVAAAAlv//AJYAAHOW//9zlgAAeZb//3qW
        AIiBlv+LgZYAwIGW/8OBlgD8gZb//4GWAACKlv//i5YAAJ6W//+elgAA35b//9+WAADylv8L8pYAHPKW/x/ylgAs8pb/O/KW
        AEzylv9T8pYAXPKW/2PylgBw8pb/e/KWAJjylv+d8pYAoPKW/6vylgC48pb/w/KWANTylv/U8pYA1/KW/9fylgDg8pb/4/KW
        AOjylv/78pYAAPiW///4lgAA/5b///+WAA6el/8PnpcATp6X/1GelwB6npf/e56XAIBomP//aJgAAIiY//+ImAAAAJn//wCZ
        AAADmf//A5kAACKZ//8lmQAAY5n//2OZAABlmf//ZZkAAHaZ//93mQCACJr//wiaACxImv8sSJoAL0ia/y9ImgCwfpv/sX6b
        AKBrnP+ha5wAqmuc/6prnACza5z/s2ucALVrnP+1a5wAAACd//8AnQAiCp3/JQqdAHAKnf9xCp0Adgqd/3cKnQCCCp3/gwqd
        ANoKnf/dCp0A9gqd//cKnQBKD53/Sw+dAF4Pnf9fD50AZA+d/2kPnQAAEp3//xKdAIgUnf+JFJ0AwhSd/8MUnQD2FJ3/9xSd
        AAA9nf//PZ0AK0Kd/ytCnQBGQp3/R0KdAFhCnf9fQp0ApEKd/6VCnQD0Qp3/9UKdAAh3nf8Td50AHHed/x93nQCEd53/p3ed
        AKx3nf+vd50AwHed/8d3nQDwd53/83edAPx3nf//d50AAHqd//96nQAAlJ3//5SdAACcnf//nJ0AAP+d////nQAAPJ7//zye
        AABPnv//T54A/Iye//2MngD/jJ7//4yeAAAbn///G58AAEuf//9LnwAA4p///+KfAEwToP9NE6AAUhOg/1MToADQE6D/2xOg
        ABAUoP8TFKAAMBSg/zMUoACCFKD/gxSgADoWoP87FqAAUhag/1MWoACUFqD/lRagALwWoP+9FqAA4Bag/+EWoADmFqD/5xag
        APQWoP/3FqAAChmg/w0ZoADCGaD/wxmgACgeoP8pHqAAwh6g/8ceoADmHqD/5x6gAG5ToP9uU6AA37ug/9+7oAD8u6D//7ug
        AAC/oP8Bv6AAaL+g/2m/oABuv6D/b7+gADzKoP8+yqAAlMqg/5vKoADSyqD//8qgAE7soP9P7KAAlOyg/5XsoACi7KD/o+yg
        AOvsoP/r7KAA+uyg//vsoAAO+qD/E/qgAFT6oP9V+qAAWvqg/1v6oABm+qD/afqgAKD6oP+h+qAAqvqg/6v6oADW+qD/1/qg
        APz6oP/9+qAAAKOh/wejoQAco6H/HaOhAAC9of//vaEAAM+h///PoQAU+KH/FfihACr4of8r+KEAXPih/134oQBu+KH/cPih
        AIj4of+I+KEANgSi/zcEogCoBKL/qQSiAMYEov/HBKIAygSi/8sEogDmBKL/5wSiAAAOov8nDqIAKw6i/y8OogA0DqL/Ow6i
        AEAOov//DqIAAGmi//9pogAAAKP//wCjAAQvo/8HL6MAHDSj/x00owBMNKP/TTSjAGw0o/9tNKMA9jSj//c0owAANaP/DzWj
        ACQ1o/9DNaMAWDWj/4s1owCgNaP/rzWjALw1o/+/NaMA8DWj//M1owA/PaP/Pz2jALI9o/+zPaMAyj2j/8s9owDWPaP/1z2j
        AAB9o///faMAHoCj/x+AowCYgKP/mYCjAOyAo//tgKMA/oCj//+AowAAjqP//46jAACxo///saMAALOj//+zowAAzKP//8yj
        ABzfo/8d36MAIN+j/yHfowBI36P/Sd+jAHzfo/9936MA2N+j/9jfowDe36P/39+jACLjo/8j46MAKOOj/ynjowBK46P/UeOj
        AADko///5KMA9vSj//b0owAFNKT/BTSkAD00pP89NKQAQjSk/0I0pABLNKT/SzSkAE40pP9ONKQAVTSk/1U0pABjNKT/YzSk
        AARlpf8FZaUAQmWl/0NlpQBGZaX/RmWlAJBlpf+RZaUAqmWl/6tlpQDQZaX/0WWlAPRlpf/1ZaUAAG+m//9vpgAAi6f//4un
        AAC9p///vacA9Nyn//fcpwAAoKj//6CoAACzqv//s6oAAAir//8PqwAAIqv//y+rAABQq///X6sAAGir//9/qwAA0Kv//9+r
        AMBRrP//UawAAACv//8brwAAHq///x+vAAAqr///LK8AAC6v//9frwAAZq///2avAIBqr///aq8AkG+v/69vrwC4b6//u2+v
        AACSr///m68AYJ6v/2OerwAAoK///6+vAJywr/+fsK8AsLCv/7OwrwC8sK//v7CvAACyr///sq8AgLiv/7+4rwAAua///7+v
        AKDJsf+/ybEAYMux/3/LsQDgy7H//8uxACbssv8n7LIA6eyy/+rssgDt7LL/7eyyAADss/8f7LMAEEy0//9PtAAAVLT//1a0
        AABYtP//W7QAOF60/z9etABgXrT/b160AHhetP9/XrQAgF+0//9/tACAgbT//4K0AACItP//j7QAEJS0/xeUtACYlLT/n5S0
        ANiUtP//lLQAgJW0/5+VtACglrT/v5a0AACYtP//r7QAcLK0/3eytADAsrT//7K0AAC4tP9/vLQAlL20/5e9tAD8yLT//8u0
        AADQtP//0bQA1NK0/9fStAAA1LT//9W0AODetP//3rQAAOm0/1/ptACQ6bT/k+m0AEDrtP9f67QAcOu0/3PrtACQELb/lxC2
        AMAQtv/fELYAABK2/38StgC4F7b/vxe2AMgXtv/PF7YAACC2//8vtgBgMLb/fzC2AAAxtv8DMrYABjK2/wYytgAIMrb/DzK2
        AHAytv9/MrYAADO2//8ztgAANrb/fza2APQ2tv/3NrYAAD22/589tgDAPbb//z22AABQtv//XLYAAGC2//+XtgAAnbb//522
        AECgtv9foLYAAK62//+vtgAAyLb//8+2AIDstv//7LYAGO22/x/ttgAA7rb/H++2AADwtv//97YAAP62///+tgA8/7b/P/+2
        AAAAt///R7cAoE63/6dOtwC0Trf/t063AKxRt/+sUbcAtFG3/7dRtwAAVLf//1W3ACVbt/8lW7cAJ1u3/zJbtwA0W7f/OFu3
        AD1bt/89W7cAgFu3/4NbtwCIW7f/n1u3AABct///X7cAAIC3//+qtwAArLf//6+3AAC2t/8JtrcAC7a3/xG2twAXtrf/H7a3
        AAC4t////7cAMAK5/zACuQCtS7n/rku5ADjAuf87wLkAgIO8//+DvACsM8D/rTPAAC43wP8vN8AARDfA/0c3wADMZsD/z2bA
        AJp8wP+afMAAgIzA/4uMwACcjMD/14zAAPSMwP/1jMAAgJDA//+QwAALo8D/C6PAACLowP8j6MAALOjA/y/owABh6MD/YejA
        AABwwf//cMEAAHfB/x93wQDKisL/y4rCAPWKwv/1isIAZK/G/2evxgAR0Mb/EdDGABPQxv8T0MYAHtDG/x7QxgA90Mb/PdDG
        AD/Qxv8/0MYAQ9DG/0PQxgBw0Mb/cdDGAO+2x//vtscAkPTH/5D0xwBkAMr/ZQDKAHoAyv97AMoAsADK/7IAygCAA8r/gQPK
        AIAEyv+fBMoA/ATK//8EygDQBcr/2wXKAAYGyv8HBsoAQgbK/0MGygBIBsr/SQbKAFcGyv9ZBsoAXAbK/10GygBnBsr/ZwbK
        AGwGyv9sBsoAbgbK/28GygByBsr/cgbKALAGyv+/BsoAygbK/8sGygAACMr/AAjKAAIIyv8FCMoADAjK/wwIygAYCMr/GAjK
        AE0Iyv9NCMoAgAjK/58IygDACMr/zwjKACAJyv8gCcoAIgnK/yMJygAwCcr/MQnKADMJyv82CcoAOQnK/zsJygBACsr/TwrK
        AHAKyv9/CsoAAQzK/wIMygARDMr/EgzKAEgMyv9IDMoAVAzK/1UMygBgDMr/YAzKAGIMyv9jDMoAagzK/2oMygBvDMr/bwzK
        AHQMyv90DMoAQA7K/0EOygBFDsr/RQ7KAEkOyv9MDsoATg7K/08OygBYDsr/WA7KAGEOyv9hDsoAaA7K/2kOygBsDsr/bQ7K
        AG8Oyv9vDsoAcg7K/3MOygB2Dsr/dw7KAHwOyv99DsoAfw7K/38OygCBDsr/gQ7KAIcOyv+IDsoAlQ7K/5UOygCXDsr/lw7K
        AJ0Oyv+fDsoAqQ7K/7AOygC4Dsr/uQ7KANAOyv/RDsoA1Q7K/9UOygDbDsr/3A7KAN4Oyv/fDsoA4Q7K/+MOygDnDsr/5w7K
        AOsOyv/vDsoA9g7K//YOygD7Dsr/+w7KAEIUyv9CFMoATxTK/08UygBXFMr/WhTKAF4Uyv9fFMoAchTK/3IUygB1FMr/dRTK
        AHgUyv94FMoAfRTK/38UygAwFcr/PxXKAIMVyv+EFcoAjRXK/44VygCTFcr/lBXKAJYVyv+aFcoAnBXK/5wVygD4Fsr//xbK
        AAwbyv8MG8oADhvK/w4bygCIG8r/iRvKAOIkyv/iJMoAACbK/wMmygAIJsr/DybKADAmyv+JJsoAjCbK/48mygCSJsr/kybK
        AJUmyv+cJsoAnibK/58mygCkJsr/qibKALAmyv+xJsoAuCbK//8mygAEKMr/BSjKAAcoyv8HKMoADyjK/w8oygCHKMr/iCjK
        AIwoyv+MKMoAjyjK/5EoygCWKMr/lijKAJsoyv+cKMoAnijK/58oygCiKMr/oijKAAgpyv8JKcoACynK/w0pygCAKcr/gCnK
        AIIpyv+DKcoAmCnK/58pygDAKcr/wCnKAMQpyv/LKcoA8CnK//8pygBMK8r/TyvKAJAryv+fK8oAECzK/x8sygAwLMr/MyzK
        AEMsyv9DLMoASizK/0osygBhLMr/YSzKAIEsyv+BLMoAhCzK/4UsygCSLMr/kyzKAAAtyv8CLcoADy3K/x8tygAQLsr/Ei7K
        ABQuyv8VLsoAIy7K/yYuygAoLsr/KC7KACsuyv8sLsoALi7K/y8uygCALsr/gC7KAOAuyv/vLsoAUi/K/1MvygBgL8r/by/K
        AH4vyv9+L8oAgC/K/4AvygCCL8r/gy/KACE0yv8iNMoALzTK/y80ygCPNMr/jzTKAIw1yv+MNcoAjzXK/481ygAAN8r/ATfK
        AAQ3yv8EN8oAEjfK/x03ygAfN8r/HzfKAMA5yv/POcoA1DnK/9s5ygDwOcr/ADrKAHA6yv9zOsoAejrK/3s6ygAAO8r/ATvK
        ANQ7yv/XO8oA7DvK/+w7ygDwO8r/8DvKADA8yv83PMoAYDzK/2c8ygBwPMr/fzzKAIQ8yv+fPMoARD3K/0c9ygBMPcr/Tz3K
        AFg9yv9bPcoAez3K/3s9ygB/Pcr/fz3KAHA+yv9zPsoA+D7K//w+ygD/Psr//z7KAFA/yv9fP8oAoD/K/78/ygD4P8r/+z/K
        AP0/yv/9P8oAAEHK/wlBygBgQcr/b0HKAKlCyv+rQsoAAEPK/wNDygAERcr/BUXKABBFyv8fRcoAAEbK/x9GygBgRsr/b0bK
        AMBGyv/PRsoAIEfK/y9HygAoSMr/L0jKAFBIyv9fSMoAcEjK/39IygCAScr/g0nKAPBJyv//ScoACErK/w9KygAkSsr/JErK
        ACpKyv8qSsoANErK/zRKygBQSsr/X0rKAP5Kyv//SsoA0EvK/99LygD8S8r//0vKAPxMyv//TMoAUE3K/1dNygBcTcr/X03K
        AAhOyv8PTsoA4E/K/+dPygD4T8r/+0/KAMBQyv/PUMoAAFHK/wNRygCwUcr/v1HKAPxTyv8RVMoAFlTK/xZUygAYVMr/H1TK
        ANBVyv/fVcoA+VbK//lWygD8Vsr//1bKAFBXyv9fV8oAIFjK/yNYygAIWcr/D1nKAGBZyv9jWcoAbFnK/29ZygB3Wcr/d1nK
        AOhZyv/vWcoAEFrK/x9aygAlWsr/JVrKAGBayv9/WsoAwVrK/8FaygDEWsr/xFrKAM1ayv/NWsoA4FrK/+9aygAAW8r/A1vK
        AGBbyv9vW8oAsFvK/79bygDgW8r//1vKAAhcyv8PXMoAMFzK/z9cygD8XMr//1zKAPxdyv//XcoASl7K/0peygBRXsr/UV7K
        AFxeyv9fXsoAAF/K/wBfygACX8r/A1/KABhfyv8fX8oA8F/K//dfygAAYMr/B3rKACB6yv8nesoAQHrK/196ygBwesr/f3rK
        AIR6yv+EesoAYHvK/297ygB0e8r/e3vKABB8yv8bfMoAa33K/2t9ygBtfcr/bX3KAHB9yv9/fcoAsH3K/799ygAAf8r/B3/K
        AAx/yv8ff8oAKH/K/z9/ygBwf8r/n3/KAMB/yv/Pf8oA1H/K//9/ygDQgcr/0IHKAACCyv8fgsoAJ4LK/yeCygDggsr//4LK
        ABCDyv8Xg8oAMIPK/z+DygDQg8r/34PKACCFyv8vhcoAOobK/zqGygCAhsr/j4bKANCGyv/fhsoAMIjK/z+IygBIiMr/SYjK
        AFCIyv9RiMoA0IjK/++IygD4iMr/+4jKAP+Iyv//iMoA54nK/+eJygCMjMr/n4zKAKCNyv+/jcoAEI7K/x+OygAEj8r/B4/K
        ABCPyv8vj8oAOI/K/z+PygBkj8r/a4/KAMSQyv/GkMoAoJLK/6+SygC4ksr/upLKALySyv+/ksoAxJLK/8+SygCQk8r/n5PK
        ACCUyv8vlMoAQJTK/3+UygAglcr/P5XKAKCVyv+/lcoA4JXK//2VygD/lcr//5XKABCWyv8vlsoAOJbK/zuWygDAlsr/z5bK
        AOCWyv8Dl8oAIZfK/yGXygCAl8r/n5fKALCYyv+/mMoAAJnK/wOZygAHmcr/B5nKADCZyv8/mcoAwJ3K/9+dygCgnsr/v57K
        APKeyv/ynsoAjKDK/42gygCPoMr/j6DKAJygyv+foMoAQ6LK/0OiygBLosr/S6LKAACkyv8PpMoAYKTK/3+kygCwpcr/v6XK
        AO+lyv/xpcoA86XK//OlygD1pcr/9aXKAPulyv//pcoA4KbK//+mygBQqMr/U6jKAICoyv+PqMoAoKjK/7+oygCAqsr/n6rK
        ANiqyv//qsoA2KvK/9+rygDoq8r/6KvKAOuryv/rq8oAAKzK/wOsygAHrMr/B6zKAACtyv8DrcoABq3K/watygAIrcr/D63K
        AHCtyv9zrcoA4K3K//+tygBArsr/T67KAHyuyv9/rsoA4LDK//+wygCgs8r/r7PKAPCzyv/3s8oAgLTK/5+0ygDQtMr/17TK
        AAi1yv8LtcoAHLXK/x+1ygBwtcr/f7XKACC2yv8vtsoAwLbK/9+2ygAAvcr/P73KAFC9yv9fvcoAuL3K/7+9ygAAv8r/AL/K
        AES/yv9fv8oAAMDK///PygAEAMv/BwDLAAoAy/8LAMsAEgDL/xIAywAYAMv/GADLACoAy/8rAMsALQDL/y8AywBRAMv/UwDL
        AFoAy/9bAMsAYADL/2EAywBoAMv/bwDLAHIAy/9zAMsAegDL/3oAywCAAMv/gADLAIIAy/+HAMsAiQDL/4kAywCOAMv/jgDL
        AJAAy/+QAMsAkgDL/5IAywCUAMv/lADLAJYAy/+YAMsAsQDL/7EAywDgAMv/4ADLAAQBy/8HAcsAEgHL/xIBywAaAcv/GwHL
        AEEBy/9DAcsARgHL/0cBywBMAcv/TQHLAFoBy/9aAcsAYQHL/2cBywBsAcv/bAHLAP0By//+AcsAQALL/0cCywBJAsv/SQLL
        AHACy/93AssAfgLL/38CywCMAsv/jALLAJYCy/+WAssAmALL/50CywCgAsv/pwLLALQCy/+1AssAxALL/8UCywDRAsv/0QLL
        ANYCy//XAssA4gLL/+MCywDlAsv/5QLLAOwCy//tAssARAPL/0QDywBIA8v/SQPLAEsDy/9LA8sAUAPL/1cDywBgA8v/YwPL
        AGkDy/9pA8sAcAPL/3gDywB7A8v/ewPLAIcDy/+HA8sAiwPL/4sDywCPA8v/jwPLAIQEy/+GBMsAlwTL/5sEywCuBMv/rwTL
        ALQEy/+0BMsAugTL/7oEywDNBMv/zQTLANAEy//TBMsA4wTL/+MEywDmBMv/5wTLAAQFy/8FBcsABwXL/wkFywALBcv/CwXL
        ABUFy/8WBcsALAXL/ywFywAuBcv/LwXLADQFy/85BcsAPAXL/z0FywByBcv/cwXLAHYFy/92BcsAeAXL/3gFywCsBcv/rAXL
        ALQFy/+2BcsAuQXL/7oFywC8Bcv/vgXLAMMFy//DBcsA1gXL/9cFywDaBcv/2wXLAIMGy/+DBssAiAbL/4gGywCKBsv/iwbL
        AI4Gy/+OBssAlgbL/5cGywCdBsv/nQbLAJ8Gy/+fBssA4AbL/+8GywD4Bsv/+QbLAIEHy/+BB8sAigfL/4sHywCTB8v/kwfL
        AJYHy/+XB8sAngfL/54HywDAB8v/wQfLAMgHy//IB8sAAAjL/wAIywAICMv/CAjLABcIy/8XCMsAGQjL/xkIywBGCMv/RgjL
        AFIIy/9SCMsAVgjL/1cIywBbCMv/WwjLAG4Iy/9vCMsAcwjL/3MIywCmCMv/pwjLAKkIy/+pCMsArQjL/60IywC4CMv/uAjL
        ALoIy/+7CMsAvgjL/8AIywDFCMv/xwjLAMsIy//LCMsA0QjL/9cIywDZCMv/2QjLANwIy//cCMsAIAnL/yAJywAkCcv/JQnL
        ADkJy/85CcsAPwnL/z8JywBBCcv/QQnLAEYJy/9ICcsASwnL/00JywBgCcv/ZQnLAGwJy/9sCcsAngnL/54JywAiCsv/IgrL
        ADgKy/84CssASgrL/0sKywBUCsv/WArLAF8Ky/9fCssAfQrL/30KywBGC8v/RgvLAEwLy/9PC8sAUgvL/1ILywBUC8v/VwvL
        AGQLy/9nC8sAbQvL/20LywB1C8v/dQvLAHoLy/96C8sAfgvL/34LywCIC8v/iwvLAI0Ly/+PC8sAtAvL/7cLywDQC8v/0wvL
        ABAMy/8QDMsAEwzL/xMMywAYDMv/GAzLADkMy/85DMsAQQzL/0IMywBGDMv/RwzLAFcMy/9XDMsAWwzL/1sMywBdDMv/XQzL
        AF8My/9fDMsAZAzL/2UMywBnDMv/ZwzLAHIMy/9yDMsAdgzL/3YMywCCDMv/ggzLAIkMy/+JDMsAxAzL/8cMywDTDMv/0wzL
        ANsMy//bDMsA4gzL/+IMywDwDMv/8wzLABINy/8SDcsAGA3L/xgNywAsDcv/LQ3LAFENy/9RDcsAWA3L/1kNywBcDcv/Xw3L
        AK0Ny/+tDcsA4A3L/+ENywDjDcv/4w3LAOkNy//pDcsAGA7L/xsOywAhDsv/IQ7LADgOy/84DssAPQ7L/z4OywBoDsv/aA7L
        AHIOy/9zDssAdg7L/3YOywCiDsv/og7LAMAOy//ADssAwg7L/8MOywDWDsv/1g7LAOcOy//nDssA9g7L//YOywAAD8v/Dw/L
        ABQPy/8WD8sAVw/L/1kPywBpD8v/aQ/LAHAPy/9wD8sAcg/L/3MPywB3D8v/dw/LAIIPy/+DD8sAlQ/L/5UPywCXD8v/lw/L
        AJwPy/+fD8sArg/L/64PywDjD8v/4w/LAOgPy//xD8sA9g/L//YPywAKEMv/ChDLAAwQy/8NEMsAEBDL/xcQywAbEMv/GxDL
        ACYQy/8mEMsAMRDL/zMQywA6EMv/OhDLAD8Qy/8/EMsAhRDL/4UQywChEMv/ohDLALoQy/+7EMsA5BDL/+QQywDuEMv/7hDL
        APAQy//wEMsA9RDL//UQywACEcv/AhHLABIRy/8SEcsAHBHL/xwRywAnEcv/JxHLADgRy/84EcsAShHL/0sRywBYEcv/WRHL
        AIgRy/+IEcsApBHL/6QRywC7Ecv/uxHLAL4Ry/+/EcsA5xHL/+cRywDpEcv/6RHLAPgRy//5EcsA/xHL//8RywACEsv/BBLL
        AAcSy/8HEssAHxLL/x8SywAlEsv/JRLLADASy/8xEssANBLL/zQSywBIEsv/SxLLAFASy/9REssAVxLL/1cSywBkEsv/ZRLL
        AGkSy/9pEssAaxLL/2sSywBuEsv/bhLLAIESy/+BEssAgxLL/4USywCQEsv/kBLLAJkSy/+ZEssAxxLL/8cSywDQEsv/0BLL
        ANMSy//TEssA1xLL/9cSywABE8v/ARPLABITy/8SE8sAGBPL/xgTywAeE8v/HhPLACQTy/8kE8sAJxPL/ycTywApE8v/KRPL
        ACwTy/8uE8sAOhPL/zoTywA8E8v/PRPLAEATy/9AE8sARBPL/0QTywBIE8v/SBPLAGUTy/9lE8sAbxPL/28TywCDE8v/gxPL
        AIUTy/+FE8sAkBPL/5ATywCTE8v/kxPLAJUTy/+VE8sAnBPL/5wTywCwE8v/sBPLALITy/+zE8sA0BPL/9ATywDkE8v/5xPL
        AOkTy//pE8sA8hPL//ITywD4E8v/+RPLAP8Ty///E8sAERTL/xEUywAoFMv/KRTLACwUy/8sFMsAMBTL/zAUywA9FMv/PRTL
        AEEUy/9BFMsAVBTL/1UUywBZFMv/WRTLAGoUy/9rFMsAcxTL/3MUywB1FMv/dxTLAHoUy/96FMsAfhTL/38UywCHFMv/hxTL
        AIoUy/+LFMsAlhTL/5YUywDmFMv/5hTLAOgUy//oFMsA7BTL/+wUywAAFcv/AhXLAAgVy/8IFcsAChXL/woVywASFcv/EhXL
        ACEVy/8iFcsAKRXL/ykVywAsFcv/LBXLAEQVy/9EFcsAUhXL/1IVywBgFcv/YxXLAHwVy/98FcsAiBXL/4kVywCRFcv/kRXL
        AM4Vy//OFcsAGBbL/xgWywAcFsv/HRbLAB8Wy/8fFssARBbL/0QWywBMFsv/TBbLAE4Wy/9OFssAVBbL/1QWywBXFsv/VxbL
        AFwWy/9fFssAYxbL/2MWywBqFsv/ahbLAHoWy/97FssAgxbL/4MWywCjFsv/oxbLAKYWy/+mFssAqhbL/6oWywCwFsv/txbL
        AMIWy//CFssA8hbL//MWywD1Fsv/9hbLAPwWy//9FssAABfL/wAXywAvF8v/LxfLAD0Xy/8/F8sASRfL/0kXywBVF8v/VRfL
        AFwXy/9fF8sAYhfL/2IXywBrF8v/axfLAHAXy/9wF8sAghfL/4IXywCMF8v/jRfLAKwXy/+sF8sAthfL/7YXywC6F8v/uxfL
        AMAXy//AF8sAxRfL/8YXywDMF8v/zxfLAOAXy//gF8sA4hfL/+cXywD5F8v/+RfLAPsXy//7F8sADRjL/w0YywASGMv/EhjL
        ABsYy/8bGMsAKxjL/ysYywA4GMv/OBjLADoYy/86GMsAQxjL/0MYywBKGMv/ShjLAE8Yy/9RGMsAVBjL/1YYywBaGMv/WhjL
        AG8Yy/9wGMsAdBjL/3QYywB6GMv/exjLAJEYy/+RGMsAmBjL/5kYywCdGMv/nRjLAKEYy/+hGMsApxjL/6cYywC6GMv/uxjL
        AMcYy//HGMsAyhjL/8oYywDUGMv/1RjLANkYy//ZGMsA2xjL/9sYywD0GMv/9BjLABMZy/8VGcsALhnL/y4ZywAwGcv/NxnL
        AEAZy/9BGcsAWxnL/1sZywBjGcv/ZBnLAGoZy/9qGcsAgxnL/4MZywCHGcv/hxnLAIoZy/+KGcsAkxnL/5MZywCZGcv/mxnL
        AKQZy/+kGcsAphnL/6YZywCuGcv/rxnLALQZy/+0GcsAthnL/7YZywC/Gcv/vxnLAMcZy//IGcsAyhnL/8sZywDQGcv/3xnL
        AOUZy//lGcsA6xnL/+wZywDyGcv/8hnLAAway/8MGssAIhrL/yIaywAxGsv/MhrLADcay/85GssAPBrL/zwaywBBGsv/QRrL
        AEQay/9EGssATBrL/0waywBQGsv/UBrLAFQay/9UGssAYRrL/2EaywBmGsv/ZxrLAHMay/90GssAgRrL/4EaywCPGsv/kBrL
        AJQay/+VGssAmhrL/5oaywCeGsv/nxrLAKoay/+qGssArRrL/60aywCwGsv/sBrLALkay/+5GssAyhrL/8saywDSGsv/0hrL
        ANYay//WGssA3hrL/94aywDgGsv/4BrLAOQay//kGssA6BrL/+gaywAAG8v/ABvLAAoby/8KG8sADxvL/xAbywAUG8v/FBvL
        ABYby/8XG8sAKBvL/ygbywAtG8v/LRvLADUby/81G8sAQRvL/0IbywBRG8v/URvLAFgby/9YG8sAZhvL/2YbywBtG8v/bRvL
        AHUby/91G8sAeRvL/3sbywB9G8v/fRvLAMgby//IG8sAyhvL/8obywDpG8v/6RvLAPEby//xG8sA+hvL//obywAKHMv/ChzL
        AAwcy/8MHMsAIRzL/yMcywArHMv/LBzLADYcy/82HMsAOBzL/zgcywBJHMv/ShzLAEwcy/9MHMsAVhzL/1YcywBYHMv/WBzL
        AHAcy/9wHMsAgxzL/4McywCIHMv/iBzLAIwcy/+MHMsAkRzL/5EcywClHMv/pRzLAKkcy/+qHMsAshzL/7McywC5HMv/uRzL
        ALscy/+7HMsAxBzL/8QcywDiHMv/4xzLAO8cy//vHMsAAh3L/wIdywAIHcv/CR3LAA0dy/8OHcsAHB3L/xwdywAuHcv/Lh3L
        ADkdy/85HcsAPR3L/z0dywA/Hcv/Px3LAEUdy/9FHcsASR3L/0kdywBRHcv/UR3LAFody/9aHcsAXx3L/18dywBkHcv/ZB3L
        AGcdy/9nHcsAcB3L/3AdywB4Hcv/ex3LALYdy/+3HcsAux3L/7sdywC9Hcv/vh3LAM0dy//NHcsA0h3L/9IdywDZHcv/2R3L
        AOMdy//jHcsA5x3L/+cdywDpHcv/6h3LAPgdy//4HcsA/h3L//8dywAQHsv/ER7LABkey/8ZHssAGx7L/xseywAdHsv/HR7L
        AEIey/9CHssAUR7L/1EeywBXHsv/Vx7LAG8ey/9vHssAeR7L/3keywB7Hsv/ex7LAJgey/+YHssAnB7L/5weywCiHsv/oh7L
        AK0ey/+tHssArx7L/68eywC7Hsv/ux7LAMIey//CHssA2R7L/9keywDcHsv/3B7LAN4ey//eHssA6B7L/+keywDrHsv/6x7L
        APAey//xHssA9h7L//YeywD6Hsv/+x7LAC0fy/8uH8sAMR/L/zEfywAzH8v/Mx/LADYfy/83H8sARR/L/0UfywBIH8v/SB/L
        AFAfy/9QH8sAVR/L/1UfywBhH8v/YR/LAGkfy/9qH8sAbB/L/20fywB8H8v/fB/LAKIfy/+iH8sArh/L/64fywCxH8v/sR/L
        ALUfy/+1H8sAux/L/7sfywC9H8v/vR/LAMwfy//MH8sA3B/L/9wfywDeH8v/3x/LAOEfy//hH8sA5R/L/+UfywD4H8v/+R/L
        AP0fy//9H8sAFCDL/xQgywAwIMv/MSDLADggy/84IMsAPCDL/zwgywA+IMv/PiDLAEQgy/9FIMsATCDL/0wgywBRIMv/USDL
        AFQgy/9VIMsAXyDL/18gywBmIMv/ZiDLAGkgy/9pIMsAgiDL/4IgywCFIMv/hSDLAIwgy/+MIMsAmCDL/5ggywC6IMv/uyDL
        AMAgy//AIMsAxCDL/8QgywDLIMv/zSDLANQgy//UIMsABCHL/wQhywAHIcv/ByHLAAshy/8PIcsAFSHL/xUhywAaIcv/GiHL
        ACAhy/8gIcsAPyHL/0AhywBDIcv/RCHLAEkhy/9JIcsATyHL/08hywBkIcv/ZCHLAHohy/96IcsAgSHL/4EhywCDIcv/gyHL
        AJEhy/+RIcsAnCHL/5whywCeIcv/nyHLAK4hy/+uIcsAuSHL/7khywDIIcv/yCHLAMohy//MIcsAziHL/88hywDWIcv/1yHL
        AOAhy//iIcsA6SHL/+khywDzIcv/8yHLAPohy//6IcsABCLL/wQiywAVIsv/FSLLABsiy/8bIssAJyLL/yciywAwIsv/MSLL
        ADYiy/82IssAOCLL/zkiywBDIsv/QyLLAEUiy/9FIssATCLL/0wiywBcIsv/XCLLAGoiy/9qIssAcSLL/3EiywCTIsv/kyLL
        AJYiy/+WIssAmCLL/5kiywChIsv/oiLLALsiy/+7IssAwCLL/8EiywDDIsv/wyLLAMYiy//GIssAzCLL/88iywDoIsv/6CLL
        APAiy//wIssA8iLL//IiywD1Isv/9SLLAPsiy//7IssAAjfL/wQ3ywAKN8v/CjfLAA03y/8NN8sAFjfL/xY3ywAeN8v/HjfL
        AF03y/9dN8sAZTfL/2U3ywBtN8v/bjfLAHQ3y/91N8sAdzfL/3c3ywCAN8v/gTfLAJI3y/+TN8sAwDfL/8A3ywDEN8v/xDfL
        ANo3y//bN8sA3TfL/903ywDgN8v/4DfLAAE4y/8BOMsABDjL/wQ4ywAMOMv/DDjLABg4y/8YOMsAJjjL/yY4ywAoOMv/KDjL
        AC44y/8uOMsAMDjL/zE4ywAzOMv/NjjLAEQ4y/9FOMsAUjjL/1U4ywBfOMv/XzjLAG44y/9uOMsAeTjL/3k4ywChOMv/oTjL
        AKk4y/+pOMsArDjL/604ywCvOMv/rzjLALc4y/+3OMsAuTjL/7k4ywC7OMv/uzjLAMA4y//AOMsAxjjL/8Y4ywDJOMv/yTjL
        ANA4y//SOMsA1jjL/9Y4ywDYOMv/2DjLAOM4y//kOMsA5zjL/+g4ywDwOMv/8DjLAPw4y//8OMsA/jjL//44ywAFOcv/BjnL
        AAw5y/8NOcsAHDnL/xw5ywAnOcv/JznLAC45y/8uOcsAOjnL/zo5ywA9Ocv/PTnLAEI5y/9COcsARTnL/0c5ywBJOcv/STnL
        AFo5y/9aOcsAZTnL/2U5ywBtOcv/bTnLAHs5y/97OcsAnTnL/505ywDIOcv/yDnLAMo5y//KOcsAzjnL/845ywDeOcv/3jnL
        AOA5y//vOcsA9jnL//c5ywD5Ocv/+TnLAP05y///OcsAAj7L/wI+ywCDPsv/gz7LAIs+y/+LPssAoT7L/6E+ywDFPsv/xT7L
        AOQ+y//nPssA6j7L/+o+ywD2Psv/9j7LAPBBy//zQcsAoEzL/6NMywCoTMv/q0zLANBMy//bTMsA8EzL//NMywC0Tcv/t03L
        ADBOy/8/TssAnE7L/59OywAAT8v/D0/LAARQy/8FUMsAIFDL/y9QywA5UMv/OVDLAIFQy/+BUMsAhFDL/4dQywCMUMv/jFDL
        AI5Qy/+fUMsAAVHL/wJRywAFUcv/BVHLAAdRy/8HUcsAEFHL/x9RywD0Ucv/91HLAABSy/8BUssAEFLL/xBSywAUUsv/FlLL
        AHBSy/9/UssA4FLL/+9SywAAU8v/A1PLAAxTy/8PU8sAOFPL/z9TywDgU8v/71PLAABWy/9mVssAaFbL/2lWywBrVsv/bFbL
        AG5Wy/9uVssAcFbL/3BWywByVsv/clbLAHRWy/91VssAeFbL/3hWywD6Vsv/+lbLAP5Wy///VssAIFjL/z9YywDAWMv/31jL
        AAhZy/8JWcsADVnL/w9ZywCFWcv/hVnLAIhZy/+LWcsAkFnL/5BZywAIWsv/D1rLAIBay//fWssAIFvL/z9bywBgW8v/b1vL
        AHhby/9/W8sAAFzL/wNcywAGXMv/BlzLAKBcy/+/XMsAAF3L/x9eywAAX8v/B1/LAGBfy/+/X8sAyF/L/9NfywDgX8v//1/L
        AAhjy/8JY8sADGPL/wxjywAOY8v/EWPLABNjy/8fY8sAUGPL/19jywAgZMv/M2TLADVky/81ZMsAN2TL/zdkywA6ZMv/OmTL
        ADxky/88ZMsAP2TL/z9kywBQZMv/f2TLAMBky//PZMsAIGjL/y9oywBgacv/n2nLAABry/8Ca8sABGvL/z9rywBFa8v/f2vL
        AKBuy/+/bssA0G7L/99uywDobsv/6m7LAFByy/9fcssA9HLL//dyywDAdsv/33bLAPF2y//xdssA+HbL//t2ywAYd8v/I3fL
        AFB3y/9Qd8sAU3fL/1N3ywBVd8v/VXfLAHF3y/93d8sAeXfL/3t3ywB+d8v//3fLADp7y/86e8sAIIDL/z+AywBggMv/f4DL
        AOCAy//kgMsA54DL/+eAywAIgcv/CIHLAAqBy/8PgcsAIILL/z+CywAghMv/P4TLAPCGy//3hssAYIfL/3+HywCgh8v/r4fL
        ANuOy//bjssA4I7L//+OywBgkMv/ZJDLAGaQy/9mkMsAapDL/3+QywAAkcv/H5HLAACUy/9TlMsAVpTL/1eUywBclcv/X5XL
        AECYy/9fmMsAgJjL/5+YywAAmcv/A5nLAMCcy///nMsAEJ7L/xeeywBooMv/b6DLAIGgy/+BoMsAwKDL/9+gywAAocv/A6HL
        ALehy/+3ocsAwKHL/9+hywCgpsv/v6bLAByny/8fp8sAAKjL/x+oywA6qsv/O6rLAACry/8Dq8sA0KvL/9CrywDgq8v/76vL
        AASuy/8ErssABq7L/wauywBgrsv/f67LAICvy/+fr8sAwK/L/1+wywCosMv/r7DLAFC4y/9fuMsAvbnL/725ywCgu8v/v7vL
        AAC9y/8BvcsABr3L/we9ywBwvcv/c73LAMC9y//fvcsA8L3L//O9ywBgvsv/b77LAPm+y//5vssAAL/L/wK/ywAFv8v/Bb/L
        AAe/y/8Hv8sAEL/L/x+/ywBAv8v/f7/LAIW/y/+Fv8sAkL/L/5+/ywAAwMv/H8DLAODBy///wcsAeMLL/3/CywBAw8v/X8PL
        AHDDy/9yw8sAdMPL/3fDywCAw8v/B8TLABzEy/8fxMsAtcnL/7bJywDsysv/78rLAEDNy/9fzcsAgs3L/4XNywCUzcv/ms3L
        AJzNy/+czcsAns3L/7vNywC9zcv/vs3LAMjNy//ZzcsA4c3L/+fNywDwzcv/983LAEDPy///z8sAINDL/z/QywDg0cv//9HL
        AADUy/8P1MsAUNTL/1/UywDo18v/79fLAKTZy/+n2csAEN/L/xDfywAV38v/F9/LAEttzv9Lbc4AAALS/x8C0gAABdL/HwXS
        ADgF0v84BdIAOgXS/z8F0gCABdL/nwXSADgH0v8/B9IAAAzS//8N0gBADtL/Xw7SAHAO0v+/D9IAgBDS/78Q0gAAFdL//xbS
        ACAX0v8/F9IAABnS//8v0gAAM9L//zXSAMA40v/fONIAAEjS//9O0gBAT9L/f0/SAOBP0v//T9IAAFLS//9T0gBIV9L/SVfS
        AHJX0v9zV9IAgFfS/79X0gDAudL//7nSAGDA0v9/wNIAAEDT//9H0wAAUNP/H2PTAEBj0/+HZtMAkGbT/69m0wDAZtP//2fT
        AACI0/8jldMALJXT/zeV0wBAldP/R5XTAFCV0/9XldMAYJXT/5OY0wCWmNP/P5vTAEKb0/+/m9MA0JvT/x+n0wBAp9P//6fT
        AABA1P9/QNQAgIHU//+B1AAAANr/Jh7aACge2v89HtoAQB7a//8f2gAAONr/f2HaAKBh2v//Y9oAWGTa//9k2gAAaNr//23a
        AMC52v/fudoA8Lna//C52gDyudr/8rnaAPS52v/0udoA9rna//e52gAAwNr//8/aAADw2v8/99oAYPfa///32gAA+dr///na
        AABI2///SNsAAFLb//9S2wCAU9v//1PbAERa2/9PWtsAAIDb//+f2wAA2Nv//+nbAArq2/8P6tsAIOrb///v2wAA8tv///fb
        AMBl3P//ZdwAAHDc//9z3ACAmNz//5jcAACa3P//m9wA8J7c//Oe3AAAoNz/Ga7cAByu3P9drtwAYK7c///P3AAA59z/P+fc
        AIDn3P//59wAQOjc/3/o3AAA6tz//+rcAADy3P8G8twACPLc///z3ACI99z/iffcAI733P+P99wAAPjc///83AAAAN3/vwzd
        AAAN3f//D90AAHrd//973QCEgN3/woDdAMSA3f/rgN0A7oDd/++A3QAAgd3//4PdAOCF3f//hd0AAIjd//+J3QAArN3//7fd
        AADA3f/Px90A4Mfd///v3QAAEN7//1/eAAB93v//fd4AgH7e//9+3gAAgN7//4/eAACg3v//o94AAKje///f3gAA8N7///ne
        AAAA3///D98AABTf//8V3wC4G9//uxvfANAd3//THd8A/B3f//wd3wD/Hd///x3fAABA3///dd8AgHnf//953wAFet//B3rf
        AA163/8Pet8AEnrf/xd63wAaet//G3rfAB163/8det8AsHvf/7d73wDEe9//x3vfAM173///gd8AAJDf//+j3wAApt///6ff
        AADA3///wd8AAMbf///H3wAAyd///8vfAADQ3///198AANzf///d3wCw39//z9/fAADw3///+98AgPzf///83wAA/t//f/7f
        AKD+3/9//98A7P/f/+//3wD8/9///f/f
        """
}
