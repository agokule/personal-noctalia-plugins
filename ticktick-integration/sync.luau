function onQuery(text: string)
    launcher.setResults(
        text,
        {{
            id = "sync",
            title = "Sync Data",
            subtitle = "Sync data from Ticktick",
            glyph = 'reload'
        }}
    )
end

function onActivate(id: string)
    noctalia.state.set('should_update', true)
    noctalia.notify("Ticktick Sync", "Started syncing data from Ticktick")
end
