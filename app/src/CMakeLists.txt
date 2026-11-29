add_library(asteroid-charge-control main.cpp)
set_target_properties(asteroid-charge-control PROPERTIES PREFIX "")

asteroid_app_qml_module(asteroid-charge-control
	main.qml
)

target_link_libraries(
	asteroid-charge-control
	PUBLIC
		Asteroid::AsteroidApp6
)

install(
	TARGETS asteroid-charge-control
	DESTINATION ${CMAKE_INSTALL_LIBDIR}
)
