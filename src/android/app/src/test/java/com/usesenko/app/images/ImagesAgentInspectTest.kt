package com.usesenko.app.images

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class ImagesAgentInspectTest {
    @Test fun agentInspectDropsCanvasOnlyOverlayKeys() {
        val document = JSONObject("""{"revision":3,"hasSelection":true,
            "selectionOutline":[[8,8,24,8,8,8]],
            "layerBounds":[{"id":2,"bounds":[0,0,10,10],"locked":false}]}""")
        val agent = ImagesModel.agentDocument(document)
        assertFalse(agent.has("selectionOutline"))
        assertFalse(agent.has("layerBounds"))
        assertEquals(3,agent.getInt("revision"))
        assertTrue(agent.getBoolean("hasSelection"))
    }
}
