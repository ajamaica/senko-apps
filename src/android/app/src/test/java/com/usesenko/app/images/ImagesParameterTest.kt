package com.usesenko.app.images

import com.usesenko.app.images.ui.ImagesCurveGraph
import com.usesenko.app.images.ui.ImagesParameter
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class ImagesParameterTest {
    private val fields = ImagesParameter.fields("""{"points":json,"stops":json,"red":json,"offset":[x,y],"gamma":number,"legacy":bool}""")

    @Test fun curveGraphMatchesPinnedPhotoCraftSplineValues() {
        // Golden samples from the actual pinned core, with sorting and clipping.
        val indices = listOf(0,256,512,1024,1536,2048,2560,3072,3584,4095)
        val cases = listOf(
            listOf(0f to 0f,127.5f to 196f,255f to 255f) to listOf(0f,0.11263269f,0.22369024f,0.43477935f,0.62066615f,0.7687496f,0.8706411f,0.93475384f,0.9736889f,1f),
            listOf(255f to 0f,64f to 250f,0f to 255f,160f to 0f) to listOf(1f,1f,1f,0.981722f,0.69950396f,0.31999546f,0.0041949637f,0f,0f,0f)
        )
        cases.forEach { (points,expected) ->
            val actual = ImagesCurveGraph.lut(points)
            indices.zip(expected).forEach { (index,value) -> assertEquals(value,actual[index],0.000001f) }
        }
    }

    @Test fun nestedAdjustmentValuesKeepTheirTypes() {
        val params = ImagesParameter.parameters(fields,message = { _,field -> field.key },values = mapOf(
            "points" to "[[0,255],[255,0]]", "stops" to "[[0,\"#000000\"],[1,\"#ffffff\"]]",
            "red" to "{\"gamma\":1.2}", "offset" to "1, 2", "legacy" to "false"
        ))
        assertEquals(255,params.getJSONArray("points").getJSONArray(0).getInt(1))
        assertEquals("#ffffff",params.getJSONArray("stops").getJSONArray(1).getString(1))
        assertTrue(params.get("red") is JSONObject)
        assertTrue(params.get("offset") is JSONArray)
        assertFalse(params.getBoolean("legacy"))
        assertFalse(params.has("gamma"))
    }

    @Test fun malformedInputFailsBeforeDispatch() {
        listOf(mapOf("points" to "[[0,1]"),mapOf("points" to "[] trailing"),
            mapOf("gamma" to "NaN"),mapOf("legacy" to "yes"),mapOf("offset" to "1,,2")
        ).forEach { values -> assertTrue(values.toString(),runCatching { ImagesParameter.parameters(fields,values) { _,field -> field.key } }.isFailure) }
    }
}
