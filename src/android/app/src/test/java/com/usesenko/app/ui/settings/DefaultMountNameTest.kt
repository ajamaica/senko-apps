package com.usesenko.app.ui.settings

import org.junit.Assert.assertEquals
import org.junit.Test

class DefaultMountNameTest {
    @Test fun leafFolderAfterTheVolume() {
        assertEquals("Bar", mountNameForDocumentId("primary:Foo/Bar"))
    }

    @Test fun volumeRootAndEmptyIdFallBack() {
        assertEquals("mount", mountNameForDocumentId("primary:"))
        assertEquals("mount", mountNameForDocumentId(""))
        assertEquals("mount", mountNameForDocumentId("primary:///"))
    }

    @Test fun idWithoutAVolumeUsesTheWholeId() {
        assertEquals("Bar", mountNameForDocumentId("Foo/Bar"))
    }

    @Test fun appDataFolderIsNamedAfterItsPackage() {
        assertEquals("com.example.app", mountNameForDocumentId("primary:Android/data/com.example.app/files"))
        assertEquals("com.example.app", mountNameForDocumentId("primary:Android/data/com.example.app"))
    }

    @Test fun androidFoldersWithoutAPackageUseTheLeaf() {
        assertEquals("data", mountNameForDocumentId("primary:Android/data"))
        assertEquals("obb", mountNameForDocumentId("primary:Android/obb"))
    }

    @Test fun spacesBecomeUnderscoresAndOuterSpaceIsTrimmed() {
        assertEquals("My_Files", mountNameForDocumentId("primary:Documents/My Files"))
        assertEquals("Notes", mountNameForDocumentId("primary:Documents/ Notes "))
    }

    @Test fun blankFolderNameFallsBack() {
        assertEquals("mount", mountNameForDocumentId("primary:Documents/   "))
    }

    @Test fun onlyTheFirstColonEndsTheVolume() {
        assertEquals("b:c", mountNameForDocumentId("primary:a/b:c"))
    }
}
