-- 插件已改名为 rex-agent-dash，配置里写旧名字也照常载入
return require(((... or "rex-session-outline"):gsub("rex%-session%-outline$", "rex-agent-dash")))
