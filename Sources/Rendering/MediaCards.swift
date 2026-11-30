import Foundation

extension StagePainter {
    /// These illustrations are local to the lyric scene. Time values come from the score.
    func mediaPanel(_ motif: LyricMotif, x: Double, y: Double, width: Double, height: Double, progress: Double) {
        let left = x-width/2, right = x+width/2
        let artX = left+53, labelX = left+100
        let t = time*motion*o.speed
        let white = pigment("#F8F6F1")
        func title(_ value: String, at yy: Double, color: Ink = pigment("#F8F6F1")) {
            text(value,x:labelX,y:yy,size:27,color:color,maxWidth:width-122,family:"System",weight:0.65,align:1)
        }
        func caption(_ value: String, at yy: Double, color: Ink) {
            text(value,x:labelX,y:yy,size:13,color:color,maxWidth:width-121,family:"System Mono",weight:0.50,align:1)
        }
        switch motif {
        case .phone:
            let green = pigment("#B7EBBD"), pale = pigment("#DAF6E3")
            rect(x,y,width,height,pigment("#203833"),radius:17)
            dot(artX,y,64+3*sin(t*3),opacity(green,0.14))
            dot(artX,y,48,green)
            motifIcon(.phone,x:artX,y:y,size:25,color:pigment("#254A3C"),phase:t)
            caption("VOICE CALL",at:y-17,color:green)
            title("Calling…",at:y+10,color:pale)
            for j in 0..<3 {
                dot(right-20-Double(j)*7,y-26,3.4,opacity(green,0.4+0.5*(1+sin(t*4-Double(j)))/2))
            }
        case .music, .wave:
            let gold = pigment("#E5BD81")
            rect(x,y,width,height,pigment("#272332"),radius:17)
            rect(artX,y,64,64,pigment("#383347"),radius:8)
            dot(artX,y,53,pigment("#13151C"))
            for j in 0..<3 {
                let angle = t*(0.9+Double(j)*0.035)
                segment(artX+cos(angle)*16,y+sin(angle)*16,artX+cos(angle)*24,y+sin(angle)*24,1.8,opacity(gold,0.7-Double(j)*0.15))
            }
            dot(artX,y,15,gold); dot(artX,y,3.2,pigment("#1B1B24"))
            caption("ON AIR",at:y-19,color:gold)
            for j in 0..<26 {
                let height = 4+(4+16*abs(sin(Double(j)*0.61+t*2.1)))*max(0.35,progress)
                rect(labelX+Double(j)*min(6.1,(width-126)/26),y+9,3.8,height,gold,radius:1.7)
            }
        case .money:
            let paper = pigment("#D3E5CB"), ink = pigment("#28392F"), dim = pigment("#4D6657")
            rect(x,y,width,height,paper,radius:15)
            rect(artX,y,61,59,pigment("#B7CFAE"),radius:10)
            motifIcon(.money,x:artX,y:y-4,size:43,color:ink,phase:t)
            caption("LYRIC RECEIPT",at:y-18,color:dim)
            title("Transfer",at:y+8,color:ink)
            for j in 0..<7 { rect(right-17,y-32+Double(j)*10,2,4,opacity(dim,0.44)) }
        case .time:
            let cream = pigment("#F1E1C1"), gold = pigment("#EAB165"), ink = pigment("#25202A")
            rect(x,y,width,height,pigment("#322A2E"),radius:16)
            dot(artX,y,63,cream); dot(artX,y,55,ink)
            for j in 0..<12 {
                let a = Double(j)*Double.pi/6
                segment(artX+sin(a)*22,y-cos(a)*22,artX+sin(a)*25,y-cos(a)*25,1.4,cream)
            }
            let a = time*2*Double.pi/60, b = time*2*Double.pi/3600
            segment(artX,y,artX+sin(a)*21,y-cos(a)*21,2.2,gold)
            segment(artX,y,artX+sin(b)*14,y-cos(b)*14,3.8,cream); dot(artX,y,5,gold)
            caption("TRACK TIME",at:y-18,color:gold)
            title(String(format:"%02d:%02d",Int(time)/60,Int(time)%60),at:y+10,color:cream)
        case .weather:
            let rain = pigment("#A6D8E5")
            rect(x,y,width,height,pigment("#253B4D"),radius:16)
            for j in 0..<16 {
                let xx = left+19+Double(j)*(width-38)/15
                let k = (Double(j)*17+t*15).truncatingRemainder(dividingBy:45)
                segment(xx,y+k-22,xx-3,y+k-15,1.6,opacity(rain,0.24))
            }
            motifIcon(.weather,x:artX,y:y-1,size:61,color:rain,phase:t)
            caption("WEATHER STUDY",at:y-16,color:rain)
            title("Atmosphere",at:y+10)
        case .photograph:
            rect(x,y,width,height,pigment("#37343A"),radius:15)
            rect(artX+4,y-2,55,69,pigment("#B4A294"),radius:2,rotation:0.11)
            rect(artX,y+1,57,71,pigment("#F4DFC6"),radius:2,rotation:-0.065)
            rect(artX-1,y-4,47,45,pigment("#AE6567"),rotation:-0.065)
            dot(artX+7,y-13,12,pigment("#EDD199"))
            segment(artX-20,y+9,artX-3,y-2,5,pigment("#60475A"))
            segment(artX-3,y-2,artX+15,y+9,5,pigment("#60475A"))
            caption("PHOTO STUDY",at:y-16,color:pigment("#D8BEAD"))
            title("Contact sheet",at:y+10)
        default:
            let tint = pigment("#F4AAB8")
            rect(x,y,width,height,pigment("#352732"),radius:16)
            motifIcon(motif,x:artX,y:y,size:49*max(0.6,progress),color:tint,phase:t)
            caption("LYRIC STUDY",at:y-15,color:tint)
            title(motif.caption,at:y+11,color:white)
        }
    }
}
