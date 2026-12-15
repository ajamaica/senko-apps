import Foundation

// Mirrors src/shared/images/ui/command-labels.json (ImagesChromeTests.testCommandLabelsMatchSharedJSON keeps them equal).
// Titles and labels are English source strings; the views look them up in Localizable.xcstrings.
enum ImagesCommandLabelTable {
    private static func c(_ id: String, _ title: String, _ params: [(String, ImagesCommandLabels.Param)] = []) -> (String, ImagesCommandLabels.Entry) {
        (id, .init(title: title, params: Dictionary(uniqueKeysWithValues: params)))
    }
    private static func p(_ name: String, _ label: String, _ min: Double? = nil, _ max: Double? = nil, _ step: Double? = nil, _ unit: String? = nil) -> (String, ImagesCommandLabels.Param) {
        (name, .init(label: label, min: min, max: max, step: step, unit: unit))
    }

    static let all: [String: ImagesCommandLabels.Entry] = Dictionary(uniqueKeysWithValues: (part0() + part1() + part2() + part3() + part4() + part5() + part6() + part7()))

    private static func part0() -> [(String, ImagesCommandLabels.Entry)] {
        [
            c("image.adjustments.desaturate", "Desaturate"),
            c("image.adjustments.brightnessContrast", "Brightness and contrast", [p("brightness", "Brightness", -150.0, 150.0, 1.0), p("contrast", "Contrast", -50.0, 100.0, 1.0), p("legacy", "Legacy method")]),
            c("image.adjustments.levels", "Levels"),
            c("image.adjustments.curves", "Curves"),
            c("image.adjustments.exposure", "Exposure", [p("exposure", "Exposure", -20.0, 20.0, 0.01), p("offset", "Offset", -0.5, 0.5, 0.01), p("gamma", "Gamma", 0.01, 9.99, 0.1)]),
            c("image.adjustments.vibrance", "Vibrance", [p("vibrance", "Vibrance", -100.0, 100.0, 1.0, "%"), p("saturation", "Saturation", -100.0, 100.0, 1.0, "%")]),
            c("image.adjustments.hueSaturation", "Hue and saturation", [p("hue", "Hue", -180.0, 180.0, 1.0, "°"), p("saturation", "Saturation", -100.0, 100.0, 1.0, "%"), p("lightness", "Lightness", -100.0, 100.0, 1.0, "%"), p("colorize", "Colorize")]),
            c("image.adjustments.colorBalance", "Color balance", [p("preserveLuminosity", "Preserve luminosity")]),
            c("image.adjustments.blackWhite", "Black and white", [p("reds", "Reds", -200.0, 300.0, 1.0), p("yellows", "Yellows", -200.0, 300.0, 1.0), p("greens", "Greens", -200.0, 300.0, 1.0), p("cyans", "Cyans", -200.0, 300.0, 1.0), p("blues", "Blues", -200.0, 300.0, 1.0), p("magentas", "Magentas", -200.0, 300.0, 1.0), p("tint", "Tint"), p("tintColor", "Tint color")]),
            c("image.adjustments.photoFilter", "Photo filter", [p("filter", "Filter"), p("color", "Color"), p("density", "Density", 0.0, 100.0, 1.0, "%"), p("preserveLuminosity", "Preserve luminosity")]),
            c("image.adjustments.channelMixer", "Channel mixer", [p("monochrome", "Monochrome")]),
            c("image.adjustments.invert", "Invert"),
            c("image.adjustments.posterize", "Posterize", [p("levels", "Levels", 2.0, 255.0, 1.0)]),
            c("image.adjustments.threshold", "Threshold", [p("level", "Level", 1.0, 255.0, 1.0)]),
            c("image.adjustments.gradientMap", "Gradient map", [p("reverse", "Reverse"), p("dither", "Dither")]),
            c("image.adjustments.selectiveColor", "Selective color", [p("method", "Method"), p("colors", "Colors"), p("cyan", "Cyan", -100.0, 100.0, 1.0), p("magenta", "Magenta", -100.0, 100.0, 1.0), p("yellow", "Yellow", -100.0, 100.0, 1.0), p("black", "Black", -100.0, 100.0, 1.0)]),
            c("image.adjustments.colorLookup", "Color lookup", [p("lut", "LUT"), p("file", "File"), p("interpolation", "Interpolation"), p("dither", "Dither")]),
            c("filter.blur.gaussianBlur", "Gaussian blur", [p("radius", "Radius", 0.1, 250.0, 0.1, "px")]),
            c("filter.blur.blur", "Blur"),
            c("filter.blur.blurMore", "Blur more"),
        ]
    }
    private static func part1() -> [(String, ImagesCommandLabels.Entry)] {
        [
            c("filter.sharpen.sharpen", "Sharpen"),
            c("filter.sharpen.sharpenMore", "Sharpen more"),
            c("filter.sharpen.sharpenEdges", "Sharpen edges"),
            c("filter.noise.despeckle", "Despeckle"),
            c("filter.blur.boxBlur", "Box blur", [p("radius", "Radius", 1.0, 250.0, 1.0, "px")]),
            c("filter.blur.motionBlur", "Motion blur", [p("angle", "Angle", -360.0, 360.0, 1.0, "°"), p("distance", "Distance", 1.0, 500.0, 1.0, "px")]),
            c("filter.blur.radialBlur", "Radial blur", [p("amount", "Amount", 1.0, 100.0, 1.0, "%"), p("method", "Method"), p("quality", "Quality"), p("centerX", "Horizontal center", 0.0, 1.0, 0.01), p("centerY", "Vertical center", 0.0, 1.0, 0.01)]),
            c("filter.blur.surfaceBlur", "Surface blur", [p("radius", "Radius", 1.0, 100.0, 1.0, "px"), p("threshold", "Threshold", 2.0, 255.0, 1.0)]),
            c("filter.sharpen.unsharpMask", "Unsharp mask", [p("amount", "Amount", 1.0, 500.0, 1.0, "%"), p("radius", "Radius", 0.1, 250.0, 0.1, "px"), p("threshold", "Threshold", 0.0, 255.0, 1.0)]),
            c("filter.sharpen.smartSharpen", "Smart sharpen", [p("amount", "Amount", 1.0, 500.0, 1.0, "%"), p("radius", "Radius", 0.1, 64.0, 0.1, "px"), p("reduceNoise", "Reduce noise", 0.0, 100.0, 1.0)]),
            c("filter.noise.addNoise", "Add noise", [p("amount", "Amount", 0.1, 100.0, 0.1, "%"), p("distribution", "Distribution"), p("monochromatic", "Monochromatic"), p("seed", "Random seed")]),
            c("filter.noise.median", "Median", [p("radius", "Radius", 1.0, 500.0, 1.0, "px")]),
            c("filter.noise.dustAndScratches", "Dust and scratches", [p("radius", "Radius", 1.0, 500.0, 1.0, "px"), p("threshold", "Threshold", 0.0, 255.0, 1.0)]),
            c("filter.pixelate.mosaic", "Mosaic", [p("cellSize", "Cell size", 2.0, 200.0, 1.0, "px")]),
            c("filter.stylize.emboss", "Emboss", [p("angle", "Angle", -180.0, 180.0, 1.0, "°"), p("height", "Height", 1.0, 100.0, 1.0), p("amount", "Amount", 1.0, 500.0, 1.0, "%")]),
            c("filter.stylize.findEdges", "Find edges"),
            c("filter.stylize.solarize", "Solarize"),
            c("filter.distort.twirl", "Twirl", [p("angle", "Angle", -360.0, 360.0, 1.0, "°")]),
            c("filter.distort.pinch", "Pinch", [p("amount", "Amount", -100.0, 100.0, 1.0, "%")]),
            c("filter.distort.spherize", "Spherize", [p("amount", "Amount", -100.0, 100.0, 1.0, "%"), p("mode", "Mode")]),
        ]
    }
    private static func part2() -> [(String, ImagesCommandLabels.Entry)] {
        [
            c("filter.distort.wave", "Wave", [p("generators", "Generators", 1.0, 50.0, 1.0), p("wavelengthMin", "Minimum wavelength", 1.0, 300.0, 1.0), p("wavelengthMax", "Maximum wavelength", 2.0, 300.0, 1.0), p("amplitudeMin", "Minimum amplitude", 1.0, 200.0, 1.0), p("amplitudeMax", "Maximum amplitude", 1.0, 200.0, 1.0), p("type", "Type"), p("undefinedAreas", "Undefined areas"), p("seed", "Random seed")]),
            c("filter.distort.ripple", "Ripple", [p("amount", "Amount", -500.0, 500.0, 1.0), p("size", "Size")]),
            c("filter.distort.polarCoordinates", "Polar coordinates", [p("mode", "Mode")]),
            c("filter.other.highPass", "High pass", [p("radius", "Radius", 0.1, 250.0, 0.1, "px")]),
            c("filter.other.minimum", "Minimum", [p("radius", "Radius", 0.2, 500.0, 0.1, "px"), p("preserve", "Preserve")]),
            c("filter.other.maximum", "Maximum", [p("radius", "Radius", 0.2, 500.0, 0.1, "px"), p("preserve", "Preserve")]),
            c("filter.other.offset", "Offset", [p("horizontal", "Horizontal", nil, nil, nil, "px"), p("vertical", "Vertical", nil, nil, nil, "px"), p("undefinedAreas", "Undefined areas")]),
            c("filter.lastFilter", "Repeat last filter"),
            c("filter.pixelate.colorHalftone", "Color halftone", [p("maxRadius", "Maximum radius", 4.0, 127.0, 1.0, "px"), p("channel1", "Channel 1 angle", -360.0, 360.0, 1.0, "°"), p("channel2", "Channel 2 angle", -360.0, 360.0, 1.0, "°"), p("channel3", "Channel 3 angle", -360.0, 360.0, 1.0, "°"), p("channel4", "Channel 4 angle", -360.0, 360.0, 1.0, "°")]),
            c("filter.pixelate.crystallize", "Crystallize", [p("cellSize", "Cell size", 3.0, 300.0, 1.0, "px"), p("seed", "Random seed")]),
            c("filter.pixelate.facet", "Facet"),
            c("filter.pixelate.fragment", "Fragment"),
            c("filter.pixelate.mezzotint", "Mezzotint", [p("type", "Type"), p("seed", "Random seed")]),
            c("filter.pixelate.pointillize", "Pointillize", [p("cellSize", "Cell size", 3.0, 300.0, 1.0, "px"), p("seed", "Random seed")]),
            c("filter.stylize.diffuse", "Diffuse", [p("mode", "Mode"), p("seed", "Random seed")]),
            c("filter.stylize.extrude", "Extrude", [p("type", "Type"), p("size", "Size", 2.0, 255.0, 1.0), p("depth", "Depth", 1.0, 255.0, 1.0), p("depthMode", "Depth mode"), p("solidFrontFaces", "Solid front faces"), p("maskIncompleteBlocks", "Mask incomplete blocks"), p("seed", "Random seed")]),
            c("filter.stylize.oilPaint", "Oil paint", [p("stylization", "Stylization", 0.1, 10.0, 0.1), p("cleanliness", "Cleanliness", 0.0, 10.0, 0.1), p("scale", "Scale", 0.1, 10.0, 0.1), p("bristleDetail", "Bristle detail", 0.0, 10.0, 0.1), p("lighting", "Lighting"), p("angle", "Angle", -180.0, 180.0, 1.0, "°"), p("shine", "Shine", 0.0, 10.0, 0.1)]),
            c("filter.stylize.tiles", "Tiles", [p("count", "Count", 1.0, 99.0, 1.0), p("maxOffset", "Max offset", 1.0, 99.0, 1.0), p("fill", "Fill"), p("seed", "Random seed")]),
            c("filter.stylize.traceContour", "Trace contour", [p("level", "Level", 0.0, 255.0, 1.0), p("edge", "Edge")]),
            c("filter.stylize.wind", "Wind", [p("method", "Method"), p("direction", "Direction"), p("seed", "Random seed")]),
        ]
    }
    private static func part3() -> [(String, ImagesCommandLabels.Entry)] {
        [
            c("filter.distort.displace", "Displace", [p("horizontal", "Horizontal", -200.0, 200.0, 1.0), p("vertical", "Vertical", -200.0, 200.0, 1.0), p("fit", "Fit"), p("undefinedAreas", "Undefined areas"), p("mapPath", "Map path")]),
            c("filter.distort.shear", "Shear", [p("amount", "Amount", -100.0, 100.0, 1.0, "%"), p("undefinedAreas", "Undefined areas")]),
            c("filter.distort.zigZag", "Zigzag", [p("amount", "Amount", -100.0, 100.0, 1.0, "%"), p("ridges", "Ridges", 0.0, 20.0, 1.0), p("style", "Style")]),
            c("filter.render.fibers", "Fibers", [p("variance", "Variance", 1.0, 64.0, 1.0), p("strength", "Strength", 1.0, 64.0, 1.0), p("seed", "Random seed")]),
            c("filter.render.lensFlare", "Lens flare", [p("brightness", "Brightness", 10.0, 300.0, 1.0), p("centerX", "Horizontal center", 0.0, 1.0, 0.01), p("centerY", "Vertical center", 0.0, 1.0, 0.01), p("lens", "Lens")]),
            c("filter.render.lightingEffects", "Lighting effects", [p("lightType", "Light type"), p("intensity", "Intensity", -100.0, 100.0, 1.0, "%"), p("lightX", "Light X", 0.0, 1.0, 0.01), p("lightY", "Light Y", 0.0, 1.0, 0.01), p("lightZ", "Light height", 0.0, 2.0, 0.01), p("targetX", "Target X", 0.0, 1.0, 0.01), p("targetY", "Target Y", 0.0, 1.0, 0.01), p("cone", "Cone angle", 1.0, 89.0, 1.0), p("hotspot", "Hotspot", 0.0, 100.0, 1.0), p("angle", "Angle", -180.0, 180.0, 1.0, "°"), p("elevation", "Elevation", 0.0, 90.0, 1.0, "°"), p("gloss", "Gloss", -100.0, 100.0, 1.0), p("metallic", "Metallic", -100.0, 100.0, 1.0), p("exposure", "Exposure", -100.0, 100.0, 1.0), p("ambience", "Ambience", -100.0, 100.0, 1.0), p("texture", "Texture"), p("height", "Height", 0.0, 100.0, 1.0), p("whiteIsHigh", "White is high")]),
            c("filter.render.relight", "Relight", [p("angle", "Angle", -180.0, 180.0, 1.0, "°"), p("elevation", "Elevation", 0.0, 90.0, 1.0, "°"), p("intensity", "Intensity", 0.0, 100.0, 1.0, "%"), p("ambient", "Ambient", 0.0, 100.0, 1.0, "%"), p("warmth", "Warmth", -100.0, 100.0, 1.0, "%"), p("softness", "Softness", 1.0, 100.0, 1.0)]),
            c("filter.noise.reduceNoise", "Reduce noise", [p("strength", "Strength", 0.0, 10.0, 1.0), p("preserveDetails", "Preserve details", 0.0, 100.0, 1.0, "%"), p("reduceColorNoise", "Reduce color noise", 0.0, 100.0, 1.0, "%"), p("sharpenDetails", "Sharpen details", 0.0, 100.0, 1.0, "%"), p("removeJpegArtifact", "Remove JPEG artifacts")]),
            c("filter.blur.smartBlur", "Smart blur", [p("radius", "Radius", 0.1, 100.0, 0.1, "px"), p("threshold", "Threshold", 0.1, 100.0, 0.1), p("quality", "Quality"), p("mode", "Mode")]),
            c("filter.blur.lensBlur", "Lens blur", [p("radius", "Radius", 0.0, 100.0, 1.0, "px"), p("shape", "Shape"), p("bladeCurvature", "Blade curvature", 0.0, 100.0, 1.0), p("rotation", "Rotation", 0.0, 360.0, 1.0, "°"), p("depthMap", "Depth map"), p("focalDistance", "Focal distance", 0.0, 255.0, 1.0), p("invert", "Invert"), p("brightness", "Brightness", 0.0, 100.0, 1.0), p("threshold", "Threshold", 0.0, 255.0, 1.0), p("noise", "Noise", 0.0, 100.0, 1.0), p("distribution", "Distribution"), p("monochromatic", "Monochromatic"), p("seed", "Random seed")]),
            c("filter.blur.shapeBlur", "Shape blur", [p("radius", "Radius", 5.0, 250.0, 1.0, "px"), p("shape", "Shape")]),
            c("filter.blurGallery.tiltShift", "Tilt-shift", [p("blur", "Blur amount", 0.0, 500.0, 1.0), p("centerX", "Horizontal center", 0.0, 1.0, 0.01), p("centerY", "Vertical center", 0.0, 1.0, 0.01), p("angle", "Angle", -90.0, 90.0, 1.0, "°"), p("focus", "Focus", 0.0, 1.0, 0.01), p("transition", "Transition", 0.01, 1.0, 0.01)]),
            c("filter.blurGallery.irisBlur", "Iris blur", [p("blur", "Blur amount", 0.0, 500.0, 1.0), p("centerX", "Horizontal center", 0.0, 1.0, 0.01), p("centerY", "Vertical center", 0.0, 1.0, 0.01), p("radiusX", "Horizontal radius", 0.01, 1.0, 0.01), p("radiusY", "Vertical radius", 0.01, 1.0, 0.01), p("angle", "Angle", -180.0, 180.0, 1.0, "°"), p("roundness", "Roundness", 0.0, 100.0, 1.0, "%"), p("feather", "Feather", 0.0, 0.99, 0.01)]),
            c("filter.blurGallery.fieldBlur", "Field blur", [p("blur", "Blur amount", 0.0, 500.0, 1.0), p("centerX", "Horizontal center", 0.0, 1.0, 0.01), p("centerY", "Vertical center", 0.0, 1.0, 0.01)]),
            c("filter.blurGallery.spinBlur", "Spin blur", [p("blurAngle", "Blur angle", 0.0, 360.0, 1.0, "°"), p("centerX", "Horizontal center", 0.0, 1.0, 0.01), p("centerY", "Vertical center", 0.0, 1.0, 0.01), p("radiusX", "Horizontal radius", 0.01, 1.0, 0.01), p("radiusY", "Vertical radius", 0.01, 1.0, 0.01), p("angle", "Angle", -180.0, 180.0, 1.0, "°")]),
            c("filter.blurGallery.pathBlur", "Path blur", [p("speed", "Speed", 0.0, 500.0, 1.0), p("taper", "Taper", 0.0, 100.0, 1.0, "%"), p("startX", "Start X", 0.0, 1.0, 0.01), p("startY", "Start Y", 0.0, 1.0, 0.01), p("endX", "End X", 0.0, 1.0, 0.01), p("endY", "End Y", 0.0, 1.0, 0.01)]),
            c("filter.other.custom", "Custom", [p("scale", "Scale"), p("offset", "Offset")]),
            c("filter.other.hsbHsl", "HSB/HSL", [p("inputMode", "Input mode"), p("rowOrder", "Row order")]),
            c("filter.video.deInterlace", "De-interlace", [p("eliminate", "Eliminate"), p("createBy", "Create by")]),
            c("filter.video.ntscColors", "NTSC colors"),
        ]
    }
    private static func part4() -> [(String, ImagesCommandLabels.Entry)] {
        [
            c("filter.other.colorToAlpha", "Color to alpha", [p("color", "Color"), p("transparencyThreshold", "Transparency threshold", 0.0, 1.0, 0.01), p("opacityThreshold", "Opacity threshold", 0.0, 1.0, 0.01)]),
            c("filter.filterGallery", "Filter gallery", [p("list", "List")]),
            c("filter.gallery.coloredPencil", "Colored pencil", [p("pencilWidth", "Pencil width", 1.0, 24.0, 1.0), p("strokePressure", "Stroke pressure", 0.0, 15.0, 1.0), p("paperBrightness", "Paper brightness", 0.0, 50.0, 1.0)]),
            c("filter.gallery.cutout", "Cutout", [p("numberOfLevels", "Number of levels", 2.0, 8.0, 1.0), p("edgeSimplicity", "Edge simplicity", 0.0, 10.0, 1.0), p("edgeFidelity", "Edge fidelity", 1.0, 3.0, 1.0)]),
            c("filter.gallery.dryBrush", "Dry brush", [p("brushSize", "Brush size", 0.0, 10.0, 1.0), p("brushDetail", "Brush detail", 0.0, 10.0, 1.0), p("texture", "Texture", 1.0, 3.0, 1.0)]),
            c("filter.gallery.filmGrain", "Film grain", [p("grain", "Grain", 0.0, 20.0, 1.0), p("highlightArea", "Highlight area", 0.0, 20.0, 1.0), p("intensity", "Intensity", 0.0, 10.0, 1.0)]),
            c("filter.gallery.fresco", "Fresco", [p("brushSize", "Brush size", 0.0, 10.0, 1.0), p("brushDetail", "Brush detail", 0.0, 10.0, 1.0), p("texture", "Texture", 1.0, 3.0, 1.0)]),
            c("filter.gallery.neonGlow", "Neon glow", [p("glowSize", "Glow size", -24.0, 24.0, 1.0), p("glowBrightness", "Glow brightness", 0.0, 50.0, 1.0)]),
            c("filter.gallery.paintDaubs", "Paint daubs", [p("brushSize", "Brush size", 1.0, 50.0, 1.0), p("sharpness", "Sharpness", 0.0, 40.0, 1.0), p("brushType", "Brush type")]),
            c("filter.gallery.paletteKnife", "Palette knife", [p("strokeSize", "Stroke size", 1.0, 50.0, 1.0), p("strokeDetail", "Stroke detail", 1.0, 3.0, 1.0), p("softness", "Softness", 0.0, 10.0, 1.0)]),
            c("filter.gallery.plasticWrap", "Plastic wrap", [p("highlightStrength", "Highlight strength", 0.0, 20.0, 1.0), p("detail", "Detail", 1.0, 15.0, 1.0), p("smoothness", "Smoothness", 1.0, 15.0, 1.0)]),
            c("filter.gallery.posterEdges", "Poster edges", [p("edgeThickness", "Edge thickness", 0.0, 10.0, 1.0), p("edgeIntensity", "Edge intensity", 0.0, 10.0, 1.0), p("posterization", "Posterization", 0.0, 6.0, 1.0)]),
            c("filter.gallery.roughPastels", "Rough pastels", [p("strokeLength", "Stroke length", 0.0, 40.0, 1.0), p("strokeDetail", "Stroke detail", 1.0, 20.0, 1.0), p("texture", "Texture"), p("scaling", "Scaling", 50.0, 200.0, 1.0), p("relief", "Relief", 0.0, 50.0, 1.0), p("light", "Light"), p("invert", "Invert")]),
            c("filter.gallery.smudgeStick", "Smudge stick", [p("strokeLength", "Stroke length", 0.0, 10.0, 1.0), p("highlightArea", "Highlight area", 0.0, 20.0, 1.0), p("intensity", "Intensity", 0.0, 10.0, 1.0)]),
            c("filter.gallery.sponge", "Sponge", [p("brushSize", "Brush size", 0.0, 10.0, 1.0), p("definition", "Definition", 0.0, 25.0, 1.0), p("smoothness", "Smoothness", 1.0, 15.0, 1.0)]),
            c("filter.gallery.underpainting", "Underpainting", [p("brushSize", "Brush size", 0.0, 40.0, 1.0), p("textureCoverage", "Texture coverage", 0.0, 40.0, 1.0), p("texture", "Texture"), p("scaling", "Scaling", 50.0, 200.0, 1.0), p("relief", "Relief", 0.0, 50.0, 1.0), p("light", "Light"), p("invert", "Invert")]),
            c("filter.gallery.watercolor", "Watercolor", [p("brushDetail", "Brush detail", 1.0, 14.0, 1.0), p("shadowIntensity", "Shadow intensity", 0.0, 10.0, 1.0), p("texture", "Texture", 1.0, 3.0, 1.0)]),
            c("filter.gallery.accentedEdges", "Accented edges", [p("edgeWidth", "Edge width", 1.0, 14.0, 1.0), p("edgeBrightness", "Edge brightness", 0.0, 50.0, 1.0), p("smoothness", "Smoothness", 1.0, 15.0, 1.0)]),
            c("filter.gallery.angledStrokes", "Angled strokes", [p("directionBalance", "Direction balance", 0.0, 100.0, 1.0), p("strokeLength", "Stroke length", 3.0, 50.0, 1.0), p("sharpness", "Sharpness", 0.0, 10.0, 1.0)]),
            c("filter.gallery.crosshatch", "Crosshatch", [p("strokeLength", "Stroke length", 3.0, 50.0, 1.0), p("sharpness", "Sharpness", 0.0, 20.0, 1.0), p("strength", "Strength", 1.0, 3.0, 1.0)]),
        ]
    }
    private static func part5() -> [(String, ImagesCommandLabels.Entry)] {
        [
            c("filter.gallery.darkStrokes", "Dark strokes", [p("balance", "Balance", 0.0, 10.0, 1.0), p("blackIntensity", "Black intensity", 0.0, 10.0, 1.0), p("whiteIntensity", "White intensity", 0.0, 10.0, 1.0)]),
            c("filter.gallery.inkOutlines", "Ink outlines", [p("strokeLength", "Stroke length", 1.0, 50.0, 1.0), p("darkIntensity", "Dark intensity", 0.0, 50.0, 1.0), p("lightIntensity", "Light intensity", 0.0, 50.0, 1.0)]),
            c("filter.gallery.spatter", "Spatter", [p("sprayRadius", "Spray radius", 0.0, 25.0, 1.0, "px"), p("smoothness", "Smoothness", 1.0, 15.0, 1.0)]),
            c("filter.gallery.sprayedStrokes", "Sprayed strokes", [p("strokeLength", "Stroke length", 0.0, 20.0, 1.0), p("sprayRadius", "Spray radius", 0.0, 25.0, 1.0, "px"), p("strokeDirection", "Stroke direction")]),
            c("filter.gallery.sumiE", "Sumi-e", [p("strokeWidth", "Stroke width", 3.0, 15.0, 1.0), p("strokePressure", "Stroke pressure", 0.0, 15.0, 1.0), p("contrast", "Contrast", 0.0, 40.0, 1.0)]),
            c("filter.gallery.diffuseGlow", "Diffuse glow", [p("graininess", "Graininess", 0.0, 10.0, 1.0), p("glowAmount", "Glow amount", 0.0, 20.0, 1.0), p("clearAmount", "Clear amount", 0.0, 20.0, 1.0)]),
            c("filter.gallery.glass", "Glass", [p("distortion", "Distortion", 0.0, 20.0, 1.0), p("smoothness", "Smoothness", 1.0, 15.0, 1.0), p("texture", "Texture"), p("scaling", "Scaling", 50.0, 200.0, 1.0), p("invert", "Invert")]),
            c("filter.gallery.oceanRipple", "Ocean ripple", [p("rippleSize", "Ripple size", 1.0, 15.0, 1.0), p("rippleMagnitude", "Ripple magnitude", 0.0, 20.0, 1.0)]),
            c("filter.gallery.basRelief", "Bas relief", [p("detail", "Detail", 1.0, 15.0, 1.0), p("smoothness", "Smoothness", 1.0, 15.0, 1.0), p("light", "Light")]),
            c("filter.gallery.chalkCharcoal", "Chalk and charcoal", [p("charcoalArea", "Charcoal area", 0.0, 20.0, 1.0), p("chalkArea", "Chalk area", 0.0, 20.0, 1.0), p("strokePressure", "Stroke pressure", 0.0, 5.0, 1.0)]),
            c("filter.gallery.charcoal", "Charcoal", [p("charcoalThickness", "Charcoal thickness", 1.0, 7.0, 1.0), p("detail", "Detail", 0.0, 5.0, 1.0), p("lightDarkBalance", "Light dark balance", 0.0, 100.0, 1.0)]),
            c("filter.gallery.chrome", "Chrome", [p("detail", "Detail", 0.0, 10.0, 1.0), p("smoothness", "Smoothness", 0.0, 10.0, 1.0)]),
            c("filter.gallery.conteCrayon", "Conté crayon", [p("foregroundLevel", "Foreground level", 1.0, 15.0, 1.0), p("backgroundLevel", "Background level", 1.0, 15.0, 1.0), p("texture", "Texture"), p("scaling", "Scaling", 50.0, 200.0, 1.0), p("relief", "Relief", 0.0, 50.0, 1.0), p("light", "Light"), p("invert", "Invert")]),
            c("filter.gallery.graphicPen", "Graphic pen", [p("strokeLength", "Stroke length", 1.0, 15.0, 1.0), p("lightDarkBalance", "Light dark balance", 0.0, 100.0, 1.0), p("strokeDirection", "Stroke direction")]),
            c("filter.gallery.halftonePattern", "Halftone pattern", [p("size", "Size", 1.0, 12.0, 1.0), p("contrast", "Contrast", 0.0, 50.0, 1.0), p("patternType", "Pattern type")]),
            c("filter.gallery.notePaper", "Note paper", [p("imageBalance", "Image balance", 0.0, 50.0, 1.0), p("graininess", "Graininess", 0.0, 20.0, 1.0), p("relief", "Relief", 0.0, 25.0, 1.0)]),
            c("filter.gallery.photocopy", "Photocopy", [p("detail", "Detail", 1.0, 24.0, 1.0), p("darkness", "Darkness", 1.0, 50.0, 1.0)]),
            c("filter.gallery.plaster", "Plaster", [p("imageBalance", "Image balance", 0.0, 50.0, 1.0), p("smoothness", "Smoothness", 1.0, 15.0, 1.0), p("light", "Light")]),
            c("filter.gallery.reticulation", "Reticulation", [p("density", "Density", 0.0, 50.0, 1.0), p("foregroundLevel", "Foreground level", 0.0, 50.0, 1.0), p("backgroundLevel", "Background level", 0.0, 50.0, 1.0)]),
            c("filter.gallery.stamp", "Stamp", [p("lightDarkBalance", "Light dark balance", 0.0, 50.0, 1.0), p("smoothness", "Smoothness", 1.0, 50.0, 1.0)]),
        ]
    }
    private static func part6() -> [(String, ImagesCommandLabels.Entry)] {
        [
            c("filter.gallery.tornEdges", "Torn edges", [p("imageBalance", "Image balance", 0.0, 50.0, 1.0), p("smoothness", "Smoothness", 1.0, 15.0, 1.0), p("contrast", "Contrast", 1.0, 25.0, 1.0)]),
            c("filter.gallery.waterPaper", "Water paper", [p("fiberLength", "Fiber length", 3.0, 50.0, 1.0), p("brightness", "Brightness", 0.0, 100.0, 1.0), p("contrast", "Contrast", 0.0, 100.0, 1.0)]),
            c("filter.gallery.glowingEdges", "Glowing edges", [p("edgeWidth", "Edge width", 1.0, 14.0, 1.0), p("edgeBrightness", "Edge brightness", 0.0, 20.0, 1.0), p("smoothness", "Smoothness", 1.0, 15.0, 1.0)]),
            c("filter.gallery.craquelure", "Craquelure", [p("crackSpacing", "Crack spacing", 2.0, 100.0, 1.0), p("crackDepth", "Crack depth", 0.0, 10.0, 1.0), p("crackBrightness", "Crack brightness", 0.0, 10.0, 1.0)]),
            c("filter.gallery.grain", "Grain", [p("intensity", "Intensity", 0.0, 100.0, 1.0), p("contrast", "Contrast", 0.0, 100.0, 1.0), p("grainType", "Grain type")]),
            c("filter.gallery.mosaicTiles", "Mosaic tiles", [p("tileSize", "Tile size", 2.0, 100.0, 1.0), p("groutWidth", "Grout width", 1.0, 15.0, 1.0), p("lightenGrout", "Lighten grout", 0.0, 10.0, 1.0)]),
            c("filter.gallery.patchwork", "Patchwork", [p("squareSize", "Square size", 0.0, 10.0, 1.0), p("relief", "Relief", 0.0, 25.0, 1.0)]),
            c("filter.gallery.stainedGlass", "Stained glass", [p("cellSize", "Cell size", 2.0, 50.0, 1.0, "px"), p("borderThickness", "Border thickness", 1.0, 20.0, 1.0), p("lightIntensity", "Light intensity", 0.0, 10.0, 1.0)]),
            c("filter.gallery.texturizer", "Texturizer", [p("texture", "Texture"), p("scaling", "Scaling", 50.0, 200.0, 1.0), p("relief", "Relief", 0.0, 50.0, 1.0), p("light", "Light"), p("invert", "Invert")]),
            c("image.adjustments.equalize", "Equalize"),
            c("filter.blur.average", "Average"),
            c("filter.render.clouds", "Clouds", [p("seed", "Random seed")]),
            c("filter.render.differenceClouds", "Difference clouds", [p("seed", "Random seed")]),
            c("filter.convertForSmartFilters", "Convert for smart filters", [p("layer", "Layer")]),
            c("filter.lensCorrection", "Lens correction", [p("profile", "Profile"), p("focalLength", "Focal length"), p("correctDistortion", "Correct distortion"), p("correctVignette", "Correct vignette"), p("correctCA", "Correct chromatic aberration"), p("autoScale", "Auto scale"), p("distortion", "Distortion", -100.0, 100.0, 1.0), p("redCyan", "Red/cyan", -100.0, 100.0, 1.0), p("blueYellow", "Blue/yellow", -100.0, 100.0, 1.0), p("vignetteAmount", "Vignette amount", -100.0, 100.0, 1.0), p("vignetteMidpoint", "Vignette midpoint", 0.0, 100.0, 1.0), p("vertical", "Vertical", -100.0, 100.0, 1.0), p("horizontal", "Horizontal", -100.0, 100.0, 1.0), p("angle", "Angle", -180.0, 180.0, 1.0), p("scale", "Scale", 50.0, 150.0, 1.0), p("edge", "Edge")]),
            c("filter.adaptiveWideAngle", "Adaptive wide angle", [p("model", "Model"), p("focalLength", "Focal length", 0.0, 200.0, 1.0), p("cropFactor", "Crop factor", 0.1, 10.0, 0.1), p("scale", "Scale", 50.0, 150.0, 1.0)]),
            c("filter.cameraRaw", "Camera Raw filter", [p("temperature", "Temperature", -100.0, 100.0, 1.0), p("tint", "Tint", -100.0, 100.0, 1.0), p("exposure", "Exposure", -5.0, 5.0, 0.01), p("contrast", "Contrast", -100.0, 100.0, 1.0), p("highlights", "Highlights", -100.0, 100.0, 1.0), p("shadows", "Shadows", -100.0, 100.0, 1.0), p("whites", "Whites", -100.0, 100.0, 1.0), p("blacks", "Blacks", -100.0, 100.0, 1.0), p("texture", "Texture", -100.0, 100.0, 1.0), p("clarity", "Clarity", -100.0, 100.0, 1.0), p("dehaze", "Dehaze", -100.0, 100.0, 1.0), p("vibrance", "Vibrance", -100.0, 100.0, 1.0), p("saturation", "Saturation", -100.0, 100.0, 1.0), p("curveHighlights", "Curve highlights", -100.0, 100.0, 1.0), p("curveLights", "Curve lights", -100.0, 100.0, 1.0), p("curveDarks", "Curve darks", -100.0, 100.0, 1.0), p("curveShadows", "Curve shadows", -100.0, 100.0, 1.0), p("gradeBlending", "Grade blending", 0.0, 100.0, 1.0), p("gradeBalance", "Grade balance", -100.0, 100.0, 1.0), p("sharpenAmount", "Sharpen amount", 0.0, 150.0, 1.0), p("sharpenRadius", "Sharpen radius", 0.5, 3.0, 0.1), p("sharpenDetail", "Sharpen detail", 0.0, 100.0, 1.0), p("sharpenMasking", "Sharpen masking", 0.0, 100.0, 1.0), p("noiseLuminance", "Noise luminance", 0.0, 100.0, 1.0), p("noiseLuminanceDetail", "Noise luminance detail", 0.0, 100.0, 1.0), p("noiseColor", "Noise color", 0.0, 100.0, 1.0), p("noiseColorDetail", "Noise color detail", 0.0, 100.0, 1.0), p("grainAmount", "Grain amount", 0.0, 100.0, 1.0), p("grainSize", "Grain size", 0.0, 100.0, 1.0), p("grainRoughness", "Grain roughness", 0.0, 100.0, 1.0), p("vignetteAmount", "Vignette amount", -100.0, 100.0, 1.0), p("vignetteMidpoint", "Vignette midpoint", 0.0, 100.0, 1.0), p("vignetteRoundness", "Vignette roundness", -100.0, 100.0, 1.0), p("vignetteFeather", "Vignette feather", 0.0, 100.0, 1.0), p("vignetteHighlights", "Vignette highlights", 0.0, 100.0, 1.0), p("vignetteStyle", "Vignette style"), p("seed", "Random seed")]),
            c("filter.vanishingPoint", "Vanishing point", [p("focalLength", "Focal length", nil, nil, nil, "px"), p("newLayer", "Add as new layer")]),
            c("image.adjustments.shadowsHighlights", "Shadows and highlights", [p("shadowAmount", "Shadow amount", 0.0, 100.0, 1.0), p("shadowTone", "Shadow tone", 0.0, 100.0, 1.0), p("shadowRadius", "Shadow radius", 0.0, 500.0, 1.0), p("highlightAmount", "Highlight amount", 0.0, 100.0, 1.0), p("highlightTone", "Highlight tone", 0.0, 100.0, 1.0), p("highlightRadius", "Highlight radius", 0.0, 500.0, 1.0), p("color", "Color", -100.0, 100.0, 1.0), p("midtone", "Midtone", -100.0, 100.0, 1.0), p("blackClip", "Black clip", 0.0, 50.0, 0.1), p("whiteClip", "White clip", 0.0, 50.0, 0.1)]),
            c("image.adjustments.replaceColor", "Replace color", [p("fuzziness", "Fuzziness", 0.0, 200.0, 1.0), p("hue", "Hue", -180.0, 180.0, 1.0, "°"), p("saturation", "Saturation", -100.0, 100.0, 1.0, "%"), p("lightness", "Lightness", -100.0, 100.0, 1.0, "%")]),
        ]
    }
    private static func part7() -> [(String, ImagesCommandLabels.Entry)] {
        [
            c("image.adjustments.matchColor", "Match color", [p("luminance", "Luminance", 1.0, 200.0, 1.0), p("intensity", "Intensity", 1.0, 200.0, 1.0), p("fade", "Fade", 0.0, 100.0, 1.0, "%"), p("neutralize", "Neutralize"), p("useSelectionInSource", "Use selection in source"), p("useSelectionInTarget", "Use selection in target")]),
            c("image.adjustments.hdrToning", "HDR toning", [p("radius", "Radius", 1.0, 500.0, 1.0, "px"), p("strength", "Strength", 0.1, 4.0, 0.1), p("gamma", "Gamma", 0.1, 2.0, 0.01), p("exposure", "Exposure", -5.0, 5.0, 0.1), p("detail", "Detail", -100.0, 300.0, 1.0), p("shadow", "Shadow", -100.0, 100.0, 1.0), p("highlight", "Highlight", -100.0, 100.0, 1.0), p("vibrance", "Vibrance", -100.0, 100.0, 1.0, "%"), p("saturation", "Saturation", -100.0, 100.0, 1.0, "%")]),
            c("image.adjustments.colorLookup.list", "List color lookup looks"),
            c("filter.liquify", "Liquify", [p("meshSize", "Mesh size", nil, nil, nil, "px"), p("layer", "Layer")]),
            c("filter.render.flame", "Flame", [p("flameType", "Flame type"), p("length", "Length", 1.0, 500.0, 1.0), p("randomizeLength", "Randomize length"), p("width", "Width", 1.0, 200.0, 1.0), p("angle", "Angle", -180.0, 180.0, 1.0, "°"), p("interval", "Interval", 1.0, 500.0, 1.0), p("adjustIntervalForLoops", "Adjust interval for loops"), p("useCustomColor", "Use custom color"), p("color", "Color"), p("turbulent", "Turbulent", 0.0, 100.0, 1.0), p("jag", "Jag", 0.0, 100.0, 1.0), p("opacity", "Opacity", 0.0, 100.0, 1.0, "%"), p("flameLines", "Flame lines", 1.0, 100.0, 1.0), p("flameBottomAlignment", "Flame bottom alignment", 0.0, 100.0, 1.0), p("flameStyle", "Flame style"), p("flameShape", "Flame shape"), p("randomizeShapes", "Randomize shapes"), p("seed", "Random seed"), p("quality", "Quality"), p("path", "Path"), p("newLayer", "Add as new layer")]),
            c("filter.render.pictureFrame", "Picture frame", [p("frame", "Frame"), p("margin", "Margin", 0.0, 30.0, 1.0), p("size", "Size", 1.0, 100.0, 1.0), p("arrangement", "Arrangement", 1.0, 100.0, 1.0), p("lines", "Lines", 1.0, 5.0, 1.0), p("thickness", "Thickness", 1.0, 100.0, 1.0), p("fade", "Fade", 0.0, 100.0, 1.0, "%"), p("vineColor", "Vine color"), p("flowerColor", "Flower color"), p("leafColor", "Leaf color"), p("seed", "Random seed"), p("newLayer", "Add as new layer")]),
            c("filter.render.tree", "Tree", [p("baseTreeType", "Base tree type", 1.0, 34.0, 1.0), p("lightDirection", "Light direction", 1.0, 5.0, 1.0), p("leavesAmount", "Leaves amount", 0.0, 100.0, 1.0), p("leavesSize", "Leaves size", 0.0, 200.0, 1.0), p("branchesHeight", "Branches height", 50.0, 300.0, 1.0), p("branchesThickness", "Branches thickness", 50.0, 200.0, 1.0), p("defaultLeaves", "Default leaves"), p("leavesColor", "Leaves color"), p("customBranchColor", "Custom branch color"), p("branchesColor", "Branches color"), p("flatShading", "Flat shading"), p("seed", "Random seed"), p("x", "X", 0.0, 1.0, 0.01), p("y", "Y", 0.0, 1.0, 0.01), p("size", "Size", 0.05, 2.0, 0.01), p("newLayer", "Add as new layer")]),
        ]
    }
}
