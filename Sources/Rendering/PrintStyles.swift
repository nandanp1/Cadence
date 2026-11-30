import Foundation

/// Time-domain choreography shared by the print and material scenes.
/// All values can be evaluated at an arbitrary media timestamp in either direction.
struct PrintPose: Equatable {
    let progress: Double
    let entrance: Double
    let impact: Double
    let anticipation: Double
    let breath: Double
    let clock: Double

    init(at time: Double, word: LyricWord, speed: Double, motion: Double) {
        let duration = max(0.018, word.end - word.start)
        let t = max(0, time - word.start)
        progress = unit(t / duration)
        let attack = max(0.018, min(0.21 / max(0.35, speed), duration * 0.52))
        entrance = motion > 0 ? ease(t / attack) : 1
        impact = motion * exp(-6.6*t/attack) * sin(t/attack*7.2)
        anticipation = motion * ease((progress-0.84)/0.16)
        breath = motion * sin(progress * .pi) * unit(duration/0.85)
        clock = time * max(0.35, speed) * motion
    }
}

private enum PrintInk {
    static let ivory = pigment("#F5EDDA")
    static let charcoal = pigment("#1B1C1E")
    static let cream = pigment("#FFE9AE")
    static let amber = pigment("#FEB845")
    static let blue = pigment("#86B7F8")
    static let violet = pigment("#B9A7DF")
    static let mint = pigment("#A5D8C6")
    static let news = pigment("#D1C3A9")
    static let night = pigment("#111923")
    static let ice = pigment("#C2FAFB")
}

private struct CutLetter {
    let stamp: WordStamp
    let center: Double
    let descent: Double
}

private final class CutWord {
    let letters: [CutLetter]
    let width: Double
    init(letters: [CutLetter], width: Double) { self.letters = letters; self.width = width }
}

@MainActor
private enum LetterCase {
    private static let cache: NSCache<NSString, CutWord> = {
        let cache = NSCache<NSString, CutWord>()
        cache.countLimit = 48
        return cache
    }()

    static func layout(_ glyphs: String, painter: StagePainter, collage: Bool) -> CutWord? {
        // Preserve shaping of joining scripts, bidi runs, emoji clusters and large imports as whole runs.
        guard !glyphs.isEmpty, glyphs.utf8.count <= 60, glyphs.allSatisfy({ c in
            c.unicodeScalars.allSatisfy { $0.value < 0x0250 || (0x2000...0x206F).contains($0.value) }
        }) else { return nil }
        let key = "\(glyphs)|\(collage)|\(painter.o.fontFamily)|\(painter.o.weight)|\(painter.o.spacing)" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        let fonts = ["Avenir Next Condensed","Palatino","Helvetica Neue","Georgia","Avenir Next Condensed"]
        var layout: [CutLetter] = []
        var cursor = 0.0
        for (i, character) in glyphs.enumerated() {
            let family = collage ? fonts[i % fonts.count] : painter.o.fontFamily
            let text = String(character)
            guard let stamp = painter.word(text, 1, family: family, weight: collage ? 0.92 : painter.o.weight) else { continue }
            let width = max(0.17, stamp.advance) + (collage ? 0.10 : 0.006)
            let descender = "gypqj,;".contains(character) ? 0.15 : 0
            layout.append(CutLetter(stamp: stamp, center: cursor + width/2, descent: descender))
            cursor += width
        }
        let result = CutWord(letters: layout, width: cursor)
        cache.setObject(result, forKey: key)
        return result
    }
}

extension StagePainter {
    func printLayout(_ style: MotionStyle, _ index: Int) {
        let cue = plan.words[index]
        let pose = PrintPose(at: time, word: cue, speed: o.speed, motion: motion)
        switch style {
        case .collage: pasteUp(cue, index: index, pose: pose)
        case .comicMotion: comicPanel(cue, index: index, pose: pose)
        default: swissSpread(cue, index: index, pose: pose)
        }
    }

    func soloType(_ style: MotionStyle, _ index: Int) {
        let cue = plan.words[index]
        let pose = PrintPose(at: time, word: cue, speed: o.speed, motion: motion)
        switch style {
        case .liquidChrome: castType(cue, pose: pose, glass: false)
        case .glass: castType(cue, pose: pose, glass: true)
        case .elasticType: elastic(cue, pose: pose)
        case .visual: illustratedType(cue, index: index, pose: pose)
        default: cinema(cue, pose: pose)
        }
    }

    private var printWidth: Double { min(845, w / globalScale * 0.83) }

    private func swissSpread(_ cue: LyricWord, index: Int, pose: PrintPose) {
        let width = printWidth, x = -width/2
        let li = plan.wordLine[index]
        let line = scene.document.lines[li]
        let lineProgress = unit((time-line.start)/max(0.01,line.end-line.start))
        let lineText = line.text.uppercased()
        let word = cue.text.uppercased()
        let heading = o.fontFamily == "System Rounded" ? "Helvetica Neue" : o.fontFamily
        let landing = (1-pose.entrance) * motion
        rect(0,-141,width,2.4,PrintInk.ivory)
        text(lineText,x:x,y:-109,size:16,color:PrintInk.ivory,maxWidth:width*0.80,
             family:"System Mono",weight:0.38,align:1)
        // An expanding field prints the ink from the left; the baseline shifts a few points on impact.
        let fieldWidth = width * (0.70 + 0.28*pose.entrance)
        rect(x+fieldWidth/2,4,fieldWidth,146,accent,slant:-0.036*motion)
        text(word,x:x+13-landing*17,y:2+pose.impact*10,size:163,color:active,maxWidth:width-29,
             family:heading,weight:min(1,o.weight+0.10),align:1,stretch:1.05+0.07*pose.breath,
             reveal:max(0.14,pose.entrance)*1.06)
        rect(0,113,width,1.4,opacity(PrintInk.ivory,0.51))
        let progress = width * lineProgress
        if progress > 0 { rect(x+progress/2,113,progress,4,PrintInk.ivory) }
        if index+1 < plan.words.count, plan.wordLine[index+1] == li {
            text(plan.words[index+1].text,x:width/2,y:148,size:31,color:opacity(ink,0.75),
                 maxWidth:width*0.58,family:heading,weight:0.37,align:-1)
        }
    }

    private func pasteUp(_ cue: LyricWord, index: Int, pose: PrintPose) {
        let width = printWidth
        let sentence = scene.document.lines[plan.wordLine[index]].text
        // A torn-underlay illusion uses two offset stocks and an irregular edge from the paper shader.
        mark(-8,64,width*0.81,69,color:PrintInk.news,kind:1,rotation:-0.065,material:3)
        mark(10,63,width*0.91,43,color:PrintInk.ivory,kind:1,rotation:-0.04,material:3)
        text(sentence,x:7,y:63,size:24,color:PrintInk.charcoal,maxWidth:width*0.83,
             family:"Courier",weight:0.67,rotation:-0.04)
        let colors = [PrintInk.ivory,ink,PrintInk.cream,PrintInk.mint,PrintInk.news]
        guard let cut = LetterCase.layout(cue.text, painter:self, collage:true), !cut.letters.isEmpty else {
            mark(0,-30,width,104,color:PrintInk.ivory,kind:1,rotation:0.02,material:3)
            text(cue.text,x:0,y:-28,size:112,color:PrintInk.charcoal,maxWidth:width*0.94)
            return
        }
        let em = min(137, width / max(cut.width,0.1))
        for (j, letter) in cut.letters.enumerated() {
            let offset = Double((j*17 + index*7)%13 - 6)
            let phase = unit((pose.progress * 4.5 - Double(j % 7)*0.075))
            let flight = motion * (1-ease(phase))
            let x = (letter.center - cut.width/2)*em + flight*offset*1.45
            let y = -27 + offset*1.85 - flight*(18+abs(offset)*3) + letter.descent*em
            let angle = offset*0.023 - flight*offset*0.02
            let stock = colors[(j+index)%colors.count]
            let width = max(letter.stamp.width*em+8, em*0.34)
            let height = (0.79+0.06*sin(Double(j)))*em
            rect(x+3,y+4,width,height,opacity(PrintInk.charcoal,0.8),rotation:angle)
            mark(x,y,width,height,color:stock,kind:1,rotation:angle,material:3)
            mark(x,y,letter.stamp.width*em,letter.stamp.height*em,color:PrintInk.charcoal,kind:0,
                 rotation:angle,texture:letter.stamp.texture)
        }
    }

    private func comicPanel(_ cue: LyricWord, index: Int, pose: PrintPose) {
        let width = printWidth*0.90, twist = -0.031
        let cream = PrintInk.cream, outline = PrintInk.charcoal
        let impact = 1 + pose.impact * 0.12
        rect(7,8,width+10,257,PrintInk.ivory,rotation:twist)
        rect(1,0,width+6,253,outline,rotation:twist)
        mark(0,-1,width,240,color:cream,kind:1,rotation:twist,material:4)
        // Paired speed lines pull the eye inward. Their travel decays during the first fraction of the word.
        for side in [-1.0,1.0] {
            for j in 0..<4 {
                let y = Double(j)*33-66
                let outer = side*width*0.46
                let length = width*(0.055+Double(j%2)*0.028)*(1+pose.impact*0.65)
                segment(outer,y+side*13,outer-side*length,y+side*6,2.2,opacity(outline,0.75))
            }
        }
        let word = cue.text.uppercased()
        let font = o.fontFamily == "System Rounded" ? "Avenir Next Condensed" : o.fontFamily
        let maxInk = width*0.81
        let rise = (1-pose.entrance)*motion*22
        text(word,x:5,y:4+rise,size:142*impact,color:accent,maxWidth:maxInk,family:font,weight:0.99,
             rotation:-0.055,slant:0.64,stretch:1.10)
        text(word,x:0,y:rise,size:142*impact,color:outline,maxWidth:maxInk,family:font,weight:0.99,
             rotation:-0.055,slant:0.64,stretch:1.10)
        let motif = plan.motifs[index]
        if motif != .none && o.icons > 0.15 {
            let x = width*0.36, y = -111.0
            dot(x+2,y+3,55,outline); dot(x,y,52,accent)
            motifIcon(motif,x:x,y:y,size:30,color:active,phase:pose.clock)
        }
    }

    private func castType(_ cue: LyricWord, pose: PrintPose, glass: Bool) {
        let size = (glass ? 173.0 : 193.0) * (1 + 0.028*pose.breath)
        let width = printWidth*0.96
        let rotation = sin(pose.clock*0.16)*0.029*o.camera
        let arch = cos(pose.clock*0.43)*0.12*o.distortion*motion
        let font = o.fontFamily == "System Rounded" ? (glass ? "Avenir Next" : "Helvetica Neue") : o.fontFamily
        let ripple = (glass ? 0.34 : 0.88) * o.distortion * motion
        let y = (1-pose.entrance)*18*motion
        if glass {
            // Ribbons refract through the letters in the fragment material.
            for k in 0..<3 {
                let offset = Double(k)*13.0
                let yy = sin(pose.clock*0.25+Double(k))*9*motion
                segment(-width*0.46,43+offset+yy,width*0.43,-43+offset+yy,1.6,
                        opacity(k == 0 ? PrintInk.ice : ink,0.18))
            }
            text(cue.text,x:-3,y:y-2,size:size,color:opacity(PrintInk.ice,0.76),maxWidth:width,
                 family:font,rotation:rotation,arch:arch,ripple:ripple)
            text(cue.text,x:3,y:y+2,size:size,color:opacity(accent,0.84),maxWidth:width,
                 family:font,rotation:rotation,arch:arch,ripple:ripple)
        } else {
            for depth in stride(from:6,through:1,by:-1) {
                let z = Double(depth)
                text(cue.text,x:z*0.52,y:y+z*1.2,size:size,color:opacity(ink,0.35+0.05*z),maxWidth:width,
                     family:font,weight:min(1,o.weight+0.12),rotation:rotation,lens:0.12*o.distortion,
                     arch:arch,ripple:ripple)
            }
        }
        text(cue.text,x:0,y:y,size:size,color:glass ? PrintInk.ice : PrintInk.ivory,maxWidth:width,
             family:font,weight:glass ? o.weight : min(1,o.weight+0.12),rotation:rotation,
             lens:glass ? 0 : 0.12*o.distortion,arch:arch,ripple:ripple,material:glass ? 2 : 1)
    }

    private func elastic(_ cue: LyricWord, pose: PrintPose) {
        let width = printWidth*0.89
        guard let cut = LetterCase.layout(cue.text,painter:self,collage:false), !cut.letters.isEmpty else {
            text(cue.text,x:0,y:0,size:172,color:ink,maxWidth:width,lens:pose.impact,arch:pose.breath*0.16,
                 stretch:1+pose.impact*0.3,ripple:motion*o.distortion*0.55)
            return
        }
        let em = min(180,width/max(0.2,cut.width))
        let count = cut.letters.count
        let attack = min(0.26/max(0.35,o.speed),max(0.035,(cue.end-cue.start)*0.58))
        for (j,letter) in cut.letters.enumerated() {
            let offset = Double(j)/Double(max(1,count-1))
            let t = max(0,time-cue.start)/attack - offset*0.34
            let wave = motion*(1-stageSpring(max(0,t)*0.91))
            let stretch = 1+min(0.78,max(-0.3,wave*0.77))*o.distortion
            let x = (letter.center-cut.width/2)*em*(1 - 0.09*wave)
            let y = (0.35-letter.stamp.height/2+letter.descent)*em - wave*(0.13+0.10*sin(offset*3.14))*em
            let color = offset < pose.progress ? ink : PrintInk.ivory
            mark(x,y,letter.stamp.width*em/sqrt(stretch),letter.stamp.height*em*stretch,color:color,kind:0,
                 rotation:wave*(offset-0.5)*0.16,arch:wave*0.29,
                 texture:letter.stamp.texture)
        }
    }

    private func cinema(_ cue: LyricWord, pose: PrintPose) {
        let family = o.fontFamily == "System Rounded" ? "Palatino" : o.fontFamily
        let weight = max(0.13, o.weight*0.45)
        guard let stamp = gpu.type.stamp(cue.text,family:family,weight:weight,spacing:o.spacing+2.55) else { return }
        let em = min(103*(1+0.018*pose.breath*o.camera),printWidth*0.71/max(0.02,stamp.width))
        let y = 14 + (1-pose.entrance)*9*motion
        // The light sweep stays inside the letter mask; the large field around the word stays quiet.
        mark(sin(pose.clock*0.16)*6*o.camera,y,stamp.width*em,stamp.height*em,
             color:opacity(PrintInk.ivory,0.88+0.12*pose.entrance),kind:0,
             blur:(1-pose.entrance)*0.022*motion,material:5,texture:stamp.texture)
    }

    private func illustratedType(_ cue: LyricWord, index: Int, pose: PrintPose) {
        let line = scene.document.lines[plan.wordLine[index]]
        let wordMotif = plan.motifs[index]
        let phraseMotif = plan.messageIndex(at: time).map { plan.messages[$0].motif } ?? .none
        let motif = wordMotif == .none ? phraseMotif : wordMotif
        let visible = motif != .none && o.icons > Double((plan.wordLine[index]*23)%67)/100
        let width = printWidth
        let left = visible ? -width*0.49 : -width*0.45
        let textWidth = visible ? width*0.66 : width*0.90
        if visible {
            let x = width*0.36, y = -13.0
            let size = 136 + 12*pose.breath
            dot(x+3,y+4,size+6,opacity(ink,0.24))
            dot(x,y,size,accent)
            motifIcon(motif,x:x,y:y,size:size*0.63,color:active,phase:pose.clock)
        }
        text(cue.text,x:left,y:-8+(1-pose.entrance)*27*motion,size:154,color:ink,maxWidth:textWidth,
             align:1,lens:0.13*o.distortion,arch:pose.breath*0.13,stretch:1+0.06*pose.impact)
        rect(0,99,width,1,opacity(ink,0.38))
        text(line.text,x:left,y:127,size:25,color:PrintInk.ivory,maxWidth:width,
             family:"System",weight:0.33,align:1)
    }
}
