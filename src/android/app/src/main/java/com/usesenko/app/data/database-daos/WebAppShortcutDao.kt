package com.usesenko.app.data.db

import androidx.room.*

@Dao
interface WebAppShortcutDao {

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun insert(entity: WebAppShortcutEntity): Unit

    @Query("DELETE FROM webapp_shortcuts WHERE id=:id")
    suspend fun deleteById(id: String): Unit

    @Query("SELECT * FROM webapp_shortcuts WHERE id=:id")
    suspend fun getById(id: String): WebAppShortcutEntity?

    @Query("SELECT * FROM webapp_shortcuts ORDER BY created_at DESC")
    suspend fun getAll(): List<WebAppShortcutEntity>

}
