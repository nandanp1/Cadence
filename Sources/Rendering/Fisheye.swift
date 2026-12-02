import Foundation

struct ReelPose: Equatable {
    let phase, speed, solo: Double
    init(_ index: Int, words: [LyricWord], at time: Double, motion: Double, tempo: Double) {
        let word = words[index]
        let length = max(0.055,word.end-word.start)
        let prior = index > 0 ? words[index-1] : nil
        let next = index+1 < words.count ? words[index+1] : nil
        let boundary = prior == nil || word.start - (prior?.end ?? 0) > 0.7
        let entry = min(length*0.54,0.215/max(0.45,tempo))
        let dt = max(0,time-word.start)
        let p = unit(dt/max(0.015,entry))
        let anticipation = next.map { ease((time - $0.start + 0.095)/0.095)*0.40 } ?? 0
        let incoming = boundary ? 0 : (1 - ease(p)) * 0.60
        phase = Double(index) - incoming + (motion > 0 ? anticipation : 0)
        speed = boundary || motion == 0 ? 0 : sin(p * .pi) * min(1.4,0.17/entry)
        let phraseLift = boundary && length > 0.36 ? (1-ease((dt-length*0.62)/max(0.06,length*0.38))) : 0
        let punctuation = word.text.last.map { ".!?…".contains($0) } ?? false
        let terminal = punctuation && length > 0.88 ?
            ease((dt-0.12)/0.21)*(1-ease((dt-length+0.19)/0.19)) : 0
        solo = max(phraseLift, terminal)
    }
}

extension StagePainter {
    /// A line timestamp moves one complete phrase through the lens. Words within it
    /// share the same entrance and highlight, including phrases that wrap onto several rows.
    func lineLens(_ index: Int, illustrations: Bool) {
        let lines = scene.document.lines
        let line = lines[index]
        let duration = max(0.025, line.end - line.start)
        let previous = index > 0 && abs(line.start - lines[index - 1].end) < 0.18
        let next = index + 1 < lines.count && abs(lines[index + 1].start - line.end) < 0.18
        let seconds = max(0, time - line.start)
        let sweep = min(duration * 0.32, 0.30 / max(0.45, o.speed))
        let enter = ease(seconds / sweep)
        let exit = next ? ease((time - lines[index + 1].start + sweep) / sweep) : 0
        let roll = motion == 0 ? 0 : (previous ? 0.52 : 0.12) * (1 - enter) - 0.48 * exit
        let glide = (1 - cos(unit(seconds / duration) * 2 * .pi)) * 0.5 * motion
        let viewWidth = w / globalScale
        let viewHeight = h / globalScale
        let wrap = min(19, max(11, Int((viewWidth / viewHeight * 8).rounded())))
        guard let centerStamp = gpu.type.stamp(line.text, family: o.fontFamily, weight: o.weight,
                                               spacing: o.spacing, wrapWidth: wrap) else { return }
        let centerHeight = min(105 * centerStamp.height, viewWidth * 0.77 * centerStamp.height / centerStamp.width,
                               viewHeight * 0.32)
        let radius = min(viewHeight * 0.34, viewWidth * 0.235)

        func paint(_ slot: Int, active isActive: Bool) {
            let q = Double(slot - index) + roll
            let center = exp(-q * q * 2.3)
            let alpha = isActive ? 1 : (0.24 + 0.46 * center) * (1 - ease((abs(q) - 0.92) / 0.57))
            guard alpha > 0.01,
                  let stamp = isActive ? centerStamp : gpu.type.stamp(lines[slot].text, family: o.fontFamily, weight: o.weight,
                                                                     spacing: o.spacing, wrapWidth: wrap) else { return }
            let motif = plan.lineMotifs[slot]
            let icon = isActive && illustrations && motif != .none && o.icons > 0 &&
                (o.icons >= 0.7 || Double((slot * 37) % 100) / 100 < o.icons)
            let size = min(105, viewWidth * (icon ? 0.70 : 0.77) / stamp.width, viewHeight * 0.32 / stamp.height)
            let zoom = (0.64 + 0.36 * center) * (1 + 0.020 * glide * o.camera)
            let width = stamp.width * size * zoom
            let height = stamp.height * size * zoom * (0.70 + 0.30 * center)
            let iconSize = min(62, max(30, height * 0.53))
            let x = (icon ? -0.55 * iconSize : 0) + Double(slot % 2 == 0 ? -1 : 1) * (1 - center) * 30
            let clearance = (centerHeight * 0.64 + height * 0.58 + 10) / sin(1.08)
            let y = sin(q * 1.08) * (isActive ? radius : max(radius, clearance))
            let rotation = -0.028 + 0.035 * tanh(q) * o.perspective
            let lens = o.distortion * (0.22 + 0.39 * center + 0.065 * glide)
            if isActive {
                let pad = min(27, size * 0.30)
                rect(x, y, width + pad * 1.6, height * (1 + lens * 0.20) + pad, accent,
                     radius: 1, rotation: rotation - 0.008, slant: -0.09)
            }
            mark(x, y, width, height, color: opacity(isActive ? active : ink, alpha), kind: 0,
                 rotation: rotation, lens: lens, arch: -0.13 * q * o.perspective,
                 slant: q * 0.13 * o.perspective, blur: abs(roll) * motion * o.blur * 0.035,
                 texture: stamp.texture)
            if icon {
                motifIcon(motif, x: x + width * 0.5 + iconSize * 0.82, y: y - height * 0.12,
                          size: iconSize, color: ink, phase: time * motion)
            }
        }
        if previous { paint(index - 1, active: false) }
        if next { paint(index + 1, active: false) }
        paint(index, active: true)
    }

    private func onstage(index: Int, token: Int, q: Double) -> Double {
        let coverage = 1-ease((abs(q)-1.02)/0.93)
        return index == token ? max(0.68,coverage) : coverage
    }

    func lensStack(_ index: Int, illustrations: Bool, duringRest: Bool = false) {
        let pose = ReelPose(index,words: plan.words,at: time,motion: motion,tempo: o.speed)
        let phase = motion == 0 ? Double(index) : pose.phase
        let word = plan.words[index]
        let sustain = unit((word.end-word.start-0.42)/1.0)
        let breath = sin(sample.wordProgress * .pi) * sustain
        let line = plan.wordLine[index]
        let lineWords = scene.document.lines[line].words
        let pace = Double(lineWords.count)/max(.ulpOfOne,scene.document.lines[line].end-scene.document.lines[line].start)
        let energy = unit(0.55 * o.audioEnergy + 0.45 * pace / 4)
        let baseScale = globalScale
        globalScale *= 1 + (0.012 * energy + 0.012 * breath) * motion * o.camera
        let lower = max(0,index-4), upper = min(plan.words.count-1,index+1)
        for j in lower...upper {
            let token = plan.words[j]
            if j<index && word.start-token.end > 1.7 { continue }
            let q = Double(j)-phase+1
            guard q > -2.0, q < 2.08 else { continue }
            let solo = j == index ? pose.solo : 0
            let center = exp(-q*q*1.72)
            let roller = sin(q*0.84)
            var y = 151*roller + q*9
            y = mix(y,0,solo)
            let scale = mix(73 + center*98,156,solo)
            let fold = max(0.39,cos(min(1.20,abs(q)*0.66)))
            let stretch = mix((0.86+0.14*fold)*(1+0.105*pose.speed*motion),1.0,solo)
            let alpha = (onstage(index: index, token: j, q: q)) * (j == index ? 1 : (1-ease(pose.solo)))
            let rotation = -0.045 + 0.056*tanh(q)*o.perspective
            let size = scale * (1 + 0.025*breath*motion)
            let stamp = self.word(token.text,size)
            let fit = min(size, (w/globalScale*0.75)/max(0.001,stamp?.width ?? 1))
            let width = (stamp?.width ?? 1)*fit
            let height = (stamp?.height ?? 0.8)*fit*stretch
            let motif = plan.motifs[j]
            let icon = illustrations && o.icons > 0 && motif != .none && (o.icons >= 0.7 || Double((j*37)%100)/100 < o.icons)
            let iconSize = min(77,max(30,height*0.62))
            let x = (icon ? -(iconSize + 14)*0.46 : 0) + sin(q*0.7)*10*o.camera*motion
            let on = j == index && !duringRest
            let lens = o.distortion*(0.3+center*0.72)
            let arch = -0.21*q*o.perspective
            if on {
                let growth = motion == 0 ? 1 : min(1,0.91+0.09*ease((time-word.start)/0.08))
                rect(x,y+height*0.025,(width+fit*0.25)*growth,height*(1.10+0.06*solo),
                     opacity(accent,alpha),radius: 1.0,rotation: rotation-0.017,slant: -0.09)
            }
            let color = opacity(on ? active : ink,alpha)
            if pose.speed > 0.1 && o.blur > 0 && motion > 0 {
                for n in [2,1] {
                    let trail = Double(n)*pose.speed*o.blur*motion
                    text(token.text,x: x-0.8*trail,y: y+trail*15,size: fit,color: opacity(color,0.105/Double(n)),
                         rotation: rotation,lens: lens,arch: arch,stretch: stretch,blur: 0.04)
                }
            }
            text(token.text,x: x,y: y,size: fit,color: color,rotation: rotation,lens: lens,arch: arch,
                 slant: q*0.34*o.perspective,stretch: stretch,blur: pose.speed*o.blur*motion*0.06,
                 ripple: pose.speed*motion*0.22,focus: on ? 0 : max(0,-q)*o.blur*1.8)
            if icon {
                motifIcon(motif,x: x+width*0.5+iconSize*0.64+8,y: y-2,size: iconSize,
                          color: opacity(accent,alpha),phase: time*motion)
            }
        }
        globalScale = baseScale
    }
}
