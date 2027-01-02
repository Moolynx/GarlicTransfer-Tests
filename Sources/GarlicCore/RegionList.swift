import Foundation

/// Makes the list of versions from the public title list, the same way as
/// Scripts/game_lists.py does for the copy inside the app.
public enum RegionList {
    private struct Title:Decodable {
        let titleId:String?
        let conceptId:Int?
        let region:String?
        let name:String?
        let contentId:String?
        private enum Key:String,CodingKey {case titleId,conceptId,region,name,contentId}
        init(from decoder:Decoder)throws {
            let values=try decoder.container(keyedBy:Key.self)
            // One odd entry must not cost the whole list.
            titleId=try? values.decode(String.self,forKey:.titleId)
            conceptId=try? values.decode(Int.self,forKey:.conceptId)
            region=try? values.decode(String.self,forKey:.region)
            name=try? values.decode(String.self,forKey:.name)
            contentId=try? values.decode(String.self,forKey:.contentId)
        }
    }
    private static let regions:[String:String]={
        var result:[String:String]=[:]
        for (region,codes) in ["US":"US UP UM UT UB UA","EU":"EU EP EM ET EB","AS":"AS HA HT HP HB","JP":"JP JA JB","KR":"KR KP"] {
            for code in codes.split(separator:" ") {result[String(code)]=region}
        }
        return result
    }()
    /// Smaller than this is not the real list.
    public static let fewest=5000
    public static func table(from json:Data,fewest:Int=fewest)throws->String {
        let titles=try JSONDecoder().decode([Title].self,from:json)
        let other=try NSRegularExpression(pattern:#"\b(soundtrack|art\s*book|bonus\s*content|demo|trial|beta|alpha|test build)\b|サウンドトラック|アートブック|ボーナスコンテンツ|体験版|原声带|试玩版|美术设定集"#,options:.caseInsensitive)
        var rows:[String:(concept:Int,region:String,name:String)]=[:],unclear=Set<String>()
        for title in titles {
            let id=String((title.titleId ?? "").split(separator:"_",omittingEmptySubsequences:false).first ?? "")
            let name=(title.name ?? "").replacingOccurrences(of:"[\t\r\n]",with:" ",options:.regularExpression).trimmingCharacters(in:.whitespaces)
            guard GameID.isPS5(id),let concept=title.conceptId,concept>0,concept<=9_007_199_254_740_991,
                  let region=title.region.flatMap({regions[$0]}),!name.isEmpty,let content=title.contentId,!content.isEmpty else{continue}
            if other.firstMatch(in:name,range:NSRange(name.startIndex...,in:name)) != nil {continue}
            let label=content.split(separator:"-").last.map(String.init) ?? content
            if label.range(of:"BETA|DEMO|TRIAL|ALPHA",options:[.regularExpression,.caseInsensitive]) != nil {continue}
            if let old=rows[id],old.concept != concept || old.region != region {unclear.insert(id)}
            else {rows[id]=(concept,region,name)}
        }
        for id in unclear {rows[id]=nil}
        let counts=Dictionary(grouping:rows.values,by:\.concept).mapValues(\.count)
        let lines=rows.filter{(counts[$0.value.concept] ?? 0)>1}.sorted{$0.key<$1.key}.map{"\($0.key)\t\($0.value.concept)\t\($0.value.region)\t\($0.value.name)"}
        guard lines.count>=fewest else{throw GarlicError.told("The list of game versions is incomplete.")}
        return lines.joined(separator:"\n")+"\n"
    }
}
